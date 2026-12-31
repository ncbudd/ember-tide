/**
 * The server's own sentence when it refused to show something (403, "That's their own sleep and phone data."), else
 * null. A refusal is not a failure: asking again gives the same answer, so a screen says why and offers no
 * "Try again". A 403 without a sentence did not come from the server (a proxy in between) and counts as a failure.
 */
export function refusal(e: unknown): string | null {
  const x = e as { status?: unknown; message?: unknown } | null | undefined;
  if (!x || x.status !== 403 || typeof x.message !== "string") return null;
  return x.message && x.message !== "403" ? x.message : null;
}
