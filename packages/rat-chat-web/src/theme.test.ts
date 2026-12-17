import { describe, expect, test } from "bun:test";
import { applyTheme, parseThemeParams, THEME_PRESETS, type ThemeTokens } from "./lib/theme";

function createMockRoot() {
  const styles = new Map<string, string>();
  const classes = new Set<string>();
  const dataset: Record<string, string> = {};

  return {
    style: {
      setProperty(name: string, value: string) {
        styles.set(name, value);
      },
      getPropertyValue(name: string) {
        return styles.get(name) ?? "";
      },
    },
    classList: {
      toggle(name: string, force?: boolean) {
        if (force === undefined) {
          if (classes.has(name)) {
            classes.delete(name);
            return false;
          }
          classes.add(name);
          return true;
        }
        if (force) classes.add(name);
        else classes.delete(name);
        return force;
      },
      contains(name: string) {
        return classes.has(name);
      },
    },
    dataset,
  } as unknown as HTMLElement;
}

describe("theme", () => {
  test("parseThemeParams decodes base64url terminalTheme", () => {
    const sample: ThemeTokens = {
      bg: "#101216",
      surface: "#181c22",
      surfaceHover: "#222730",
      border: "#2e3440",
      text: "#eceff4",
      textMuted: "#9aa4b2",
      accent: "#5d9cff",
      success: "#30a46c",
      danger: "#e5484d",
      warn: "#f5a524",
      isDark: true,
    };
    const encoded = Buffer.from(JSON.stringify(sample), "utf8").toString("base64url");
    const parsed = parseThemeParams(`?token=abc&terminalTheme=${encoded}`);
    expect(parsed).toEqual(sample);
  });

  test("parseThemeParams prefers named themePreset over terminalTheme, except auto", () => {
    const sample = THEME_PRESETS["github-light"]!;
    const encoded = Buffer.from(JSON.stringify(sample), "utf8").toString("base64url");

    const preset = parseThemeParams(`?terminalTheme=${encoded}&themePreset=tokyo-night`);
    expect(preset).toEqual(THEME_PRESETS["tokyo-night"]!);

    const autoPreset = parseThemeParams(`?terminalTheme=${encoded}&themePreset=auto`);
    expect(autoPreset).toEqual(sample);

    const invalid = parseThemeParams("?terminalTheme=not-valid-b64");
    expect(invalid).toBeNull();
  });

  test("applyTheme sets CSS variables and toggles .dark class", () => {
    const root = createMockRoot();
    const darkApplied = applyTheme(THEME_PRESETS["catppuccin-mocha"], root);
    expect(darkApplied).toBe(true);
    expect(root.classList.contains("dark")).toBe(true);
    expect(root.style.getPropertyValue("--bg")).toBe("#1e1e2e");
    expect(root.style.getPropertyValue("--background")).toBe("#1e1e2e");
    expect(root.style.getPropertyValue("--foreground")).toBe("#cdd6f4");
    expect(root.style.getPropertyValue("--primary")).toBe("#89b4fa");
    expect(root.style.getPropertyValue("--glass-tint")).toBe("#262637");
    expect(root.style.getPropertyValue("--aurora-base")).toBe("#1e1e2e");
    expect(root.dataset.rexThemeActive).toBe("1");

    const lightApplied = applyTheme(THEME_PRESETS["github-light"], root);
    expect(lightApplied).toBe(true);
    expect(root.classList.contains("dark")).toBe(false);
    expect(root.style.getPropertyValue("--bg")).toBe("#ffffff");
    expect(root.style.getPropertyValue("--text")).toBe("#1f2328");

    expect(applyTheme(null, root)).toBe(false);
  });
});
