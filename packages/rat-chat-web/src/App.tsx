import { ChatApp } from "./components/ChatApp";
import { applyTheme, parseThemeParams } from "./lib/theme";

if (typeof window !== "undefined") {
  applyTheme(parseThemeParams(window.location.search));
}

export function App() {
  return <ChatApp />;
}

export default App;
