export interface PixelAppConfig {
  bridgeUrl: string;
  transparent: boolean;
  theme?: string;
}

export interface TerminalThemePayload {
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

export interface PixelThemeInput {
  bg: readonly [number, number, number, number];
  fg: readonly [number, number, number, number];
  muted: readonly [number, number, number, number];
  accent: readonly [number, number, number, number];
  field: readonly [number, number, number, number];
  fieldBorder: readonly [number, number, number, number];
  hover: readonly [number, number, number, number];
  red: readonly [number, number, number, number];
  green: readonly [number, number, number, number];
  yellow: readonly [number, number, number, number];
}

function rgbaToHex(rgba: readonly [number, number, number, number]): string {
  const [r, g, b] = rgba;
  return (
    "#" +
    [r, g, b]
      .map((c) => Math.max(0, Math.min(255, Math.round(c))).toString(16).padStart(2, "0"))
      .join("")
  );
}

function isDarkRgba(rgba: readonly [number, number, number, number]): boolean {
  const [r, g, b] = rgba;
  return (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255 < 0.5;
}

export function buildTerminalTheme<TColors>(
  colors: TColors | undefined,
  makeThemeFn: (c: TColors) => PixelThemeInput,
): TerminalThemePayload | null {
  if (!colors) return null;
  const theme = makeThemeFn(colors);
  return {
    bg: rgbaToHex(theme.bg),
    surface: rgbaToHex(theme.field),
    surfaceHover: rgbaToHex(theme.hover),
    border: rgbaToHex(theme.fieldBorder),
    text: rgbaToHex(theme.fg),
    textMuted: rgbaToHex(theme.muted),
    accent: rgbaToHex(theme.accent),
    success: rgbaToHex(theme.green),
    danger: rgbaToHex(theme.red),
    warn: rgbaToHex(theme.yellow),
    isDark: isDarkRgba(theme.bg),
  };
}

export function buildWebViewUrl(
  bridgeUrl: string,
  terminalTheme: TerminalThemePayload | null,
  themePreset?: string,
): string {
  const url = new URL(bridgeUrl);
  if (terminalTheme) {
    const encoded = Buffer.from(JSON.stringify(terminalTheme), "utf8").toString("base64url");
    url.searchParams.set("terminalTheme", encoded);
  }
  if (themePreset) {
    url.searchParams.set("themePreset", themePreset);
  }
  return url.toString();
}

export function parsePixelAppConfig(
  argv: string[] = process.argv.slice(2),
  env: Record<string, string | undefined> = process.env,
): PixelAppConfig {
  let bridgeUrl = env.RAT_BRIDGE_URL ?? "";
  let transparent = env.RAT_TRANSPARENT === "1";
  let theme = env.RAT_THEME || undefined;

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--url" && i + 1 < argv.length) {
      bridgeUrl = argv[i + 1];
      i += 1;
    } else if (arg === "--transparent") {
      transparent = true;
    } else if (arg === "--theme" && i + 1 < argv.length) {
      theme = argv[i + 1];
      i += 1;
    }
  }

  if (!bridgeUrl) {
    throw new Error("Missing bridge URL (--url or RAT_BRIDGE_URL).");
  }

  return { bridgeUrl, transparent, theme };
}
