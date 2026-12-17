export interface ThemeTokens {
  bg: string;
  surface: string;
  surfaceHover: string;
  border: string;
  text: string;
  textMuted: string;
  accent: string;
  success: string;
  danger: string;
  warn: string;
  isDark: boolean;
}

export type ThemePresetName =
  | "auto"
  | "dark"
  | "light"
  | "tokyo-night"
  | "catppuccin-mocha"
  | "gruvbox-dark"
  | "nord"
  | "rose-pine"
  | "solarized-dark"
  | "github-light";

export const THEME_PRESETS: Record<ThemePresetName, ThemeTokens | null> = {
  auto: null,
  dark: {
    bg: "#16181d",
    surface: "#1f2229",
    surfaceHover: "#2a2e38",
    border: "#343946",
    text: "#eef0f5",
    textMuted: "#98a0b3",
    accent: "#5d9cff",
    success: "#30a46c",
    danger: "#e5484d",
    warn: "#f5a524",
    isDark: true,
  },
  light: {
    bg: "#f7f8fa",
    surface: "#ffffff",
    surfaceHover: "#eef0f4",
    border: "#d8dce5",
    text: "#181b20",
    textMuted: "#5e6675",
    accent: "#2563eb",
    success: "#16a34a",
    danger: "#dc2626",
    warn: "#d97706",
    isDark: false,
  },
  "tokyo-night": {
    bg: "#1a1b26",
    surface: "#24283b",
    surfaceHover: "#2f3549",
    border: "#3b4261",
    text: "#c0caf5",
    textMuted: "#7aa2f7",
    accent: "#7aa2f7",
    success: "#9ece6a",
    danger: "#f7768e",
    warn: "#e0af68",
    isDark: true,
  },
  "catppuccin-mocha": {
    bg: "#1e1e2e",
    surface: "#262637",
    surfaceHover: "#313244",
    border: "#45475a",
    text: "#cdd6f4",
    textMuted: "#a6adc8",
    accent: "#89b4fa",
    success: "#a6e3a1",
    danger: "#f38ba8",
    warn: "#f9e2af",
    isDark: true,
  },
  "gruvbox-dark": {
    bg: "#282828",
    surface: "#32302f",
    surfaceHover: "#3c3836",
    border: "#504945",
    text: "#ebdbb2",
    textMuted: "#a89984",
    accent: "#83a598",
    success: "#b8bb26",
    danger: "#fb4934",
    warn: "#fabd2f",
    isDark: true,
  },
  nord: {
    bg: "#2e3440",
    surface: "#3b4252",
    surfaceHover: "#434c5e",
    border: "#4c566a",
    text: "#eceff4",
    textMuted: "#d8dee9",
    accent: "#88c0d0",
    success: "#a3be8c",
    danger: "#bf616a",
    warn: "#ebcb8b",
    isDark: true,
  },
  "rose-pine": {
    bg: "#191724",
    surface: "#1f1d2e",
    surfaceHover: "#26233a",
    border: "#403d52",
    text: "#e0def4",
    textMuted: "#908caa",
    accent: "#c4a7e7",
    success: "#9ccfd8",
    danger: "#eb6f92",
    warn: "#f6c177",
    isDark: true,
  },
  "solarized-dark": {
    bg: "#002b36",
    surface: "#073642",
    surfaceHover: "#0d4352",
    border: "#26535f",
    text: "#eee8d5",
    textMuted: "#93a1a1",
    accent: "#268bd2",
    success: "#859900",
    danger: "#dc322f",
    warn: "#b58900",
    isDark: true,
  },
  "github-light": {
    bg: "#ffffff",
    surface: "#f6f8fa",
    surfaceHover: "#eaeef2",
    border: "#d0d7de",
    text: "#1f2328",
    textMuted: "#656d76",
    accent: "#0969da",
    success: "#1a7f37",
    danger: "#cf222e",
    warn: "#9a6700",
    isDark: false,
  },
};

function decodeBase64Url(input: string): string {
  const normalized = input.replace(/-/g, "+").replace(/_/g, "/");
  const padded = normalized + "=".repeat((4 - (normalized.length % 4)) % 4);
  if (typeof atob === "function") {
    const binary = atob(padded);
    const bytes = Uint8Array.from(binary, (c) => c.charCodeAt(0));
    return new TextDecoder().decode(bytes);
  }
  return Buffer.from(padded, "base64").toString("utf8");
}

function isValidThemeTokens(value: unknown): value is ThemeTokens {
  if (!value || typeof value !== "object") return false;
  const record = value as Record<string, unknown>;
  const stringKeys = [
    "bg",
    "surface",
    "surfaceHover",
    "border",
    "text",
    "textMuted",
    "accent",
    "success",
    "danger",
    "warn",
  ] as const;
  return (
    stringKeys.every((key) => typeof record[key] === "string" && record[key].length > 0) &&
    typeof record.isDark === "boolean"
  );
}

export function parseThemeParams(search: string): ThemeTokens | null {
  const params = new URLSearchParams(search);
  const presetParam = (params.get("themePreset") ?? params.get("theme"))?.trim();
  if (presetParam && Object.prototype.hasOwnProperty.call(THEME_PRESETS, presetParam)) {
    const presetTheme = THEME_PRESETS[presetParam as ThemePresetName];
    if (presetTheme) {
      return presetTheme;
    }
  }

  const encoded = params.get("terminalTheme");
  if (!encoded) return null;
  try {
    const parsed: unknown = JSON.parse(decodeBase64Url(encoded));
    return isValidThemeTokens(parsed) ? parsed : null;
  } catch {
    return null;
  }
}

export function applyTheme(
  theme: ThemeTokens | null,
  root: HTMLElement | null = typeof document !== "undefined" ? document.documentElement : null,
): boolean {
  if (!theme || !root) return false;

  const vars: Record<string, string> = {
    "--bg": theme.bg,
    "--surface": theme.surface,
    "--surface-hover": theme.surfaceHover,
    "--border": theme.border,
    "--text": theme.text,
    "--text-muted": theme.textMuted,
    "--accent": theme.accent,
    "--success": theme.success,
    "--danger": theme.danger,
    "--warn": theme.warn,
    "--background": theme.bg,
    "--foreground": theme.text,
    "--card": theme.surface,
    "--card-foreground": theme.text,
    "--popover": theme.surface,
    "--popover-foreground": theme.text,
    "--secondary": theme.surface,
    "--secondary-foreground": theme.text,
    "--muted": theme.surfaceHover,
    "--muted-foreground": theme.textMuted,
    "--input": theme.border,
    "--primary": theme.accent,
    "--destructive": theme.danger,
    "--glass-tint": theme.surface,
    "--glass-label": theme.text,
    "--glass-label-secondary": theme.textMuted,
    "--glass-border-color": theme.border,
    "--aurora-base": theme.bg,
  };

  for (const [key, value] of Object.entries(vars)) {
    root.style.setProperty(key, value);
  }
  root.classList.toggle("dark", theme.isDark);
  root.dataset.rexThemeActive = "1";
  return true;
}
