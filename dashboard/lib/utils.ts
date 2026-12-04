import { clsx, type ClassValue } from "clsx";
import { twMerge } from "tailwind-merge";

/// Standard shadcn/ui class-name helper. Merges Tailwind classes
/// (resolving conflicts e.g. `p-4` + `p-6` → `p-6`) so component
/// variants can compose cleanly.
export function cn(...inputs: ClassValue[]) {
  return twMerge(clsx(inputs));
}
