import { describe, expect, test } from "bun:test";
import { makeTheme } from "../node_modules/@zenbu-labs/pixel/dist/theme";
import { parseCliArgs } from "../src/cli";
import {
  buildTerminalTheme,
  buildWebViewUrl,
  parsePixelAppConfig,
} from "../src/pixel-theme";

describe("rat-chat theme wiring", () => {
  test("parseCliArgs supports --theme on new, open, and serve", () => {
    const prevTheme = process.env.RAT_THEME;
    delete process.env.RAT_THEME;
    try {
      expect(parseCliArgs(["new", "/tmp/state", "--theme", "tokyo-night"]).theme).toBe("tokyo-night");
      expect(parseCliArgs(["open", "/tmp/state", "--theme", "nord"]).theme).toBe("nord");
      expect(parseCliArgs(["serve", "/tmp/state", "--theme", "gruvbox-dark"]).theme).toBe("gruvbox-dark");

      process.env.RAT_THEME = "catppuccin-mocha";
      expect(parseCliArgs(["open", "/tmp/state"]).theme).toBe("catppuccin-mocha");
    } finally {
      if (prevTheme !== undefined) process.env.RAT_THEME = prevTheme;
      else delete process.env.RAT_THEME;
    }
  });

  test("parsePixelAppConfig reads --theme and RAT_THEME", () => {
    expect(
      parsePixelAppConfig(["--url", "http://127.0.0.1:9999/?token=abc", "--theme", "nord"], {}),
    ).toEqual({
      bridgeUrl: "http://127.0.0.1:9999/?token=abc",
      transparent: false,
      theme: "nord",
    });

    expect(
      parsePixelAppConfig([], {
        RAT_BRIDGE_URL: "http://127.0.0.1:9999/?token=abc",
        RAT_THEME: "rose-pine",
      }),
    ).toEqual({
      bridgeUrl: "http://127.0.0.1:9999/?token=abc",
      transparent: false,
      theme: "rose-pine",
    });
  });

  test("buildTerminalTheme and buildWebViewUrl encode terminalTheme and themePreset", () => {
    expect(buildTerminalTheme(undefined, makeTheme)).toBeNull();

    const palette = Array.from({ length: 16 }, () => [120, 130, 140, 255] as [number, number, number, number]);
    palette[12] = [93, 156, 255, 255];
    palette[9] = [229, 72, 77, 255];
    palette[10] = [48, 164, 108, 255];
    palette[11] = [245, 165, 36, 255];

    const theme = buildTerminalTheme({
      background: [26, 27, 38, 255],
      foreground: [192, 202, 245, 255],
      palette,
    }, makeTheme);
    expect(theme).not.toBeNull();
    expect(theme!.bg).toBe("#1a1b26");
    expect(theme!.text).toBe("#c0caf5");
    expect(theme!.accent).toBe("#5d9cff");
    expect(theme!.success).toBe("#30a46c");
    expect(theme!.danger).toBe("#e5484d");
    expect(theme!.warn).toBe("#f5a524");
    expect(theme!.isDark).toBe(true);

    const url = new URL(buildWebViewUrl("http://127.0.0.1:4321/?token=tok123", theme, "tokyo-night"));
    expect(url.searchParams.get("token")).toBe("tok123");
    expect(url.searchParams.get("themePreset")).toBe("tokyo-night");
    const decoded = JSON.parse(
      Buffer.from(url.searchParams.get("terminalTheme")!, "base64url").toString("utf8"),
    );
    expect(decoded).toEqual(theme);
  });
});
