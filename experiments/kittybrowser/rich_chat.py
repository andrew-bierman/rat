"""Validate explicit browser selections and adapt the shared rich owner protocol."""
import base64
import binascii
import json
import os
from pathlib import Path
import stat
import unicodedata

from presenter import owner_paths
from rex_chat import Owner

RICH_REQUEST = 2 * 1024 * 1024
TEXT_EXTENSIONS = {".txt", ".md", ".csv", ".json", ".log"}
IMAGE_TYPES = {"image/png", "image/jpeg"}
MAX_IMAGE = 1024 * 1024
MAX_TEXT = 64 * 1024
MAX_REFERENCE = 16 * 1024 * 1024


class RichOwner(Owner):
    def __init__(self, state, location):
        super().__init__(state, location)
        self.capabilities = self.binding.get("prompt_capabilities") or {}
        if self.capabilities:
            self.request_limit = RICH_REQUEST

    def read(self, operation, **fields):
        if operation == "replay" and self.capabilities:
            fields.update(rich=True, limit=1)
        return super().read(operation, **fields)


def recorded_project(owner):
    state = Path(owner.config["state"])
    if owner_paths(state) != owner.instance["paths"]:
        raise ValueError("Owner changed before reading its project directory.")
    with open(state / "launch.json", "rb", opener=open_private_record) as file:
        record = json.loads(file.read(1024 * 1024 + 1))
    if owner_paths(state) != owner.instance["paths"]:
        raise ValueError("Owner changed while reading its project directory.")
    cwd = record.get("cwd") if isinstance(record, dict) else None
    if not isinstance(cwd, str):
        raise ValueError("Invalid owner project directory.")
    root = Path(cwd)
    if not root.is_absolute():
        raise ValueError("Invalid owner project directory.")
    return root.resolve(strict=True)


def open_private_record(path, flags):
    fd = os.open(path, flags | os.O_NOFOLLOW | os.O_NONBLOCK)
    info = os.fstat(fd)
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        os.close(fd)
        raise ValueError("Expected the owner's private launch record.")
    return fd


def component(value):
    return (isinstance(value, str) and 0 < len(value.encode("utf-8")) <= 255
            and value not in {".", ".."}
            and not any(char in "/\\" or unicodedata.category(char) == "Cc" for char in value))


def valid_context(text):
    return (isinstance(text, str) and len(text.encode("utf-8")) <= MAX_TEXT
            and not any(unicodedata.category(char) == "Cc" and char not in "\t\n\r" for char in text))


def file_reference(project, path, project_identity):
    parts = path.split("/") if isinstance(path, str) else []
    if not parts or len(parts) > 32 or not all(component(part) for part in parts):
        raise ValueError("Use a relative project path without traversal or symbolic links.")
    suffix = Path(parts[-1]).suffix.lower()
    if suffix not in TEXT_EXTENSIONS | {".pdf"}:
        raise ValueError("File references support text files or PDFs.")
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    descriptor = os.open(project, flags)
    try:
        if project_identity is not None and not os.path.samestat(os.fstat(descriptor), project_identity):
            raise ValueError("The owner project directory has changed.")
        for part in parts[:-1]:
            nested = os.open(part, flags, dir_fd=descriptor)
            os.close(descriptor)
            descriptor = nested
        entry = os.stat(parts[-1], dir_fd=descriptor, follow_symlinks=False)
    finally:
        os.close(descriptor)
    if not stat.S_ISREG(entry.st_mode) or entry.st_nlink != 1 or entry.st_size > MAX_REFERENCE:
        raise ValueError("Select a regular text or PDF file of at most 16 MiB.")
    uri = project.joinpath(*parts).as_uri()
    if len(uri.removeprefix("file:///")) > 4096:
        raise ValueError("File reference path is too long.")
    return {"type": "resource_link", "uri": uri, "name": parts[-1], "size": entry.st_size}


def attachments(items, caps, project, project_identity=None):
    if not isinstance(items, list) or len(items) > 8:
        raise ValueError("Attach at most eight items.")
    output = []
    for item in items:
        if not isinstance(item, dict):
            raise ValueError("Invalid attachment.")
        mode = item.get("type")
        if mode == "reference" and caps.get("resourceLink") is True and item.keys() == {"type", "path"}:
            try:
                output.append(file_reference(project, item["path"], project_identity))
            except OSError:
                raise ValueError("That file is unavailable inside this project.") from None
        elif mode == "text" and caps.get("embeddedContext") is True and item.keys() == {"type", "name", "text"}:
            name, text = item["name"], item["text"]
            if (not component(name) or Path(name).suffix.lower() not in TEXT_EXTENSIONS
                    or not valid_context(text)):
                raise ValueError("Embed a UTF-8 text file of at most 64 KiB.")
            # File inputs deliberately disclose only the selected file's name and bytes.
            uri = (Path("/rat-attachment") / str(len(output) + 1) / name).as_uri()
            output.append({"type": "resource", "uri": uri, "text": text})
        elif mode == "image" and caps.get("image") is True and item.keys() == {"type", "mimeType", "data"}:
            mime, data = item["mimeType"], item["data"]
            if (not isinstance(mime, str) or mime not in IMAGE_TYPES or not isinstance(data, str)
                    or len(data) > ((MAX_IMAGE + 2) // 3) * 4):
                raise ValueError("Attach a PNG or JPEG image of at most 1 MiB.")
            try:
                size = len(base64.b64decode(data, validate=True))
            except (binascii.Error, ValueError):
                raise ValueError("Invalid image data.") from None
            if not 0 < size <= MAX_IMAGE:
                raise ValueError("Attach a PNG or JPEG image of at most 1 MiB.")
            output.append({"type": "image", "mimeType": mime, "data": data})
        else:
            raise ValueError("This agent does not support that attachment, or its fields are invalid.")
    return output
