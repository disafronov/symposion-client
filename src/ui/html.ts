// Escaping and presentation labels for the mobile views.

const HTML_ESCAPES: Record<string, string> = {
  "&": "&amp;",
  "<": "&lt;",
  ">": "&gt;",
  '"': "&quot;",
  "'": "&#39;",
};

/** Escape a value for HTML text or a double-quoted attribute. */
export function escapeHtml(value: unknown): string {
  return String(value ?? "").replace(/[&<>"']/g, (char) => HTML_ESCAPES[char] ?? char);
}

/** Escape a value for a double-quoted attribute. */
export function escapeAttr(value: unknown): string {
  return escapeHtml(value);
}

const CHOICE_LABELS: Record<string, string> = {
  rock: "Rock",
  paper: "Paper",
  scissors: "Scissors",
};

/** Presentation label for a server-provided choice value. */
export function choiceLabel(choice: string): string {
  const key = choice.toLowerCase();
  return CHOICE_LABELS[key] ?? (choice.length > 0 ? choice[0]!.toUpperCase() + choice.slice(1) : choice);
}

/** Presentation label for the server-provided outcome of the caller. */
export function outcomeLabel(outcome: "win" | "loss" | "draw" | null): string {
  switch (outcome) {
    case "win":
      return "You win";
    case "loss":
      return "You lose";
    case "draw":
      return "Draw";
    default:
      return "";
  }
}
