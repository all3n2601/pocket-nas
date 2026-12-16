import { createContext, useContext } from "react";
import type { ThemeName } from "../theme";

export type ShellState = {
  theme: ThemeName;
  onToggleTheme: () => void;
  username?: string;
};

export const ShellContext = createContext<ShellState>({
  theme: "light",
  onToggleTheme: () => {},
});

export function useShell(): ShellState {
  return useContext(ShellContext);
}
