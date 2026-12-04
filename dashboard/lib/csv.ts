// Tiny CSV helpers — no library dependency. CSV is one of those
// formats where rolling it yourself is the right call (escape rules
// are simple, common libraries add 30KB for things we don't need).
//
// Spec we follow (RFC 4180-ish):
//   - Comma-separated.
//   - CRLF line endings (Excel prefers this).
//   - Fields containing comma / quote / newline get wrapped in
//     double quotes.
//   - Quotes inside a quoted field are escaped by doubling.

/// Escape one CSV cell. Pass any stringifiable value; nulls become
/// empty cells.
export function csvCell(value: unknown): string {
  if (value === null || value === undefined) return "";
  const s = typeof value === "string" ? value : String(value);
  if (s.length === 0) return "";
  // Escape if it contains a special character; otherwise raw.
  if (/[",\r\n]/.test(s)) {
    return `"${s.replace(/"/g, '""')}"`;
  }
  return s;
}

/// Build a single CSV row (joined cells + CRLF).
export function csvRow(cells: unknown[]): string {
  return cells.map(csvCell).join(",") + "\r\n";
}
