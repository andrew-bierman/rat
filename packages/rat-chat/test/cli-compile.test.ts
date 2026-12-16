import { afterEach, describe, expect, test } from "bun:test";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { startMockOwner, type MockOwnerController } from "./mock-owner";
import {
  findPixelPackageDir,
  getLegacyPixelBootstrapDir,
  getPixelBootstrapDir,
  parseCliArgs,
} from "../src/cli";

const BINARY_PATH = path.resolve(import.meta.dir, "../dist/rat-chat");

let mockOwner: MockOwnerController | null = null;

afterEach(async () => {
  if (mockOwner) {
    await mockOwner.close();
    mockOwner = null;
  }
});

describe("compiled dist/rat-chat binary", () => {
  test("dist/rat-chat --help and --version work", async () => {
    expect(fs.existsSync(BINARY_PATH)).toBe(true);

    const helpProc = Bun.spawn([BINARY_PATH, "--help"], {
      stdout: "pipe",
      stderr: "pipe",
    });
    const helpOut = await new Response(helpProc.stdout).text();
    const helpCode = await helpProc.exited;
    expect(helpCode).toBe(0);
    expect(helpOut).toContain("Usage:");
    expect(helpOut).toContain("rat-chat serve");

    const verProc = Bun.spawn([BINARY_PATH, "--version"], {
      stdout: "pipe",
      stderr: "pipe",
    });
    const verOut = await new Response(verProc.stdout).text();
    const verCode = await verProc.exited;
    expect(verCode).toBe(0);
    expect(verOut.trim()).toContain("rat-chat");
  });

  test("dist/rat-chat serve <stateDir> prints JSON and serves /api/state", async () => {
    mockOwner = await startMockOwner();
    const proc = Bun.spawn([BINARY_PATH, "serve", mockOwner.stateDir], {
      stdout: "pipe",
      stderr: "pipe",
    });

    try {
      const reader = proc.stdout.getReader();
      const decoder = new TextDecoder();
      let line = "";
      while (!line.includes("\n")) {
        const { done, value } = await reader.read();
        if (done) break;
        line += decoder.decode(value, { stream: true });
      }
      reader.releaseLock();

      const info = JSON.parse(line.trim()) as { url: string; token: string; port: number };
      expect(info.port).toBeGreaterThan(0);
      expect(info.token.length).toBe(64);
      expect(info.url).toContain(`http://127.0.0.1:${info.port}/?token=${info.token}`);

      const res = await fetch(`http://127.0.0.1:${info.port}/api/state`, {
        headers: {
          "X-Rat-Token": info.token,
          "X-Rat-Panel": "1",
        },
      });
      expect(res.status).toBe(200);
      const body = (await res.json()) as { session: string };
      expect(body.session).toBe("acp-test-123");
    } finally {
      proc.kill("SIGTERM");
      await proc.exited;
    }
  });

  test("parseCliArgs supports setup and findPixelPackageDir respects PIXEL_PACKAGE_DIR and XDG_DATA_HOME", () => {
    expect(parseCliArgs(["setup"]).command).toBe("setup");

    const prevPkgDir = process.env.PIXEL_PACKAGE_DIR;
    const prevXdg = process.env.XDG_DATA_HOME;
    try {
      process.env.PIXEL_PACKAGE_DIR = "/tmp/custom-pixel-pkg";
      expect(findPixelPackageDir()).toBe("/tmp/custom-pixel-pkg");
      delete process.env.PIXEL_PACKAGE_DIR;

      process.env.XDG_DATA_HOME = "/Users/andrewbierman/.cache/rat-pixel/xdg-test";
      expect(getPixelBootstrapDir()).toBe(
        "/Users/andrewbierman/.cache/rat-pixel/xdg-test/rex-pixel",
      );
      expect(getLegacyPixelBootstrapDir()).toBe(
        "/Users/andrewbierman/.cache/rat-pixel/xdg-test/rat-chat/pixel",
      );
    } finally {
      if (prevPkgDir !== undefined) process.env.PIXEL_PACKAGE_DIR = prevPkgDir;
      else delete process.env.PIXEL_PACKAGE_DIR;
      if (prevXdg !== undefined) process.env.XDG_DATA_HOME = prevXdg;
      else delete process.env.XDG_DATA_HOME;
    }
  });

  test("findPixelPackageDir prefers <xdg>/rex-pixel over <xdg>/rat-chat/pixel", () => {
    const prevPkgDir = process.env.PIXEL_PACKAGE_DIR;
    const prevXdg = process.env.XDG_DATA_HOME;
    const cacheBase = path.join(os.homedir(), ".cache", "rex-pixel", "tmp");
    fs.mkdirSync(cacheBase, { recursive: true });
    const tmpXdg = fs.mkdtempSync(path.join(cacheBase, "rat-chat-xdg-"));
    try {
      delete process.env.PIXEL_PACKAGE_DIR;
      process.env.XDG_DATA_HOME = tmpXdg;

      const sharedPkg = path.join(tmpXdg, "rex-pixel", "node_modules", "@zenbu-labs", "pixel");
      const legacyPkg = path.join(tmpXdg, "rat-chat", "pixel", "node_modules", "@zenbu-labs", "pixel");
      fs.mkdirSync(path.join(sharedPkg, "dist"), { recursive: true });
      fs.mkdirSync(path.join(legacyPkg, "dist"), { recursive: true });
      fs.writeFileSync(path.join(sharedPkg, "dist", "bootstrap.js"), "");
      fs.writeFileSync(path.join(legacyPkg, "dist", "bootstrap.js"), "");

      expect(findPixelPackageDir([])).toBe(sharedPkg);

      fs.rmSync(path.join(tmpXdg, "rex-pixel"), { recursive: true, force: true });
      expect(findPixelPackageDir([])).toBe(legacyPkg);
    } finally {
      fs.rmSync(tmpXdg, { recursive: true, force: true });
      if (prevPkgDir !== undefined) process.env.PIXEL_PACKAGE_DIR = prevPkgDir;
      else delete process.env.PIXEL_PACKAGE_DIR;
      if (prevXdg !== undefined) process.env.XDG_DATA_HOME = prevXdg;
      else delete process.env.XDG_DATA_HOME;
    }
  });
});
