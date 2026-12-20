// La logica di una stanza, senza WebSocket né Cloudflare: si prova con
// vitest da sola. Il Durable Object (room.ts) la collega ai socket.
//
// Spec: docs/superpowers/specs/2026-12-08-device-relay-cloudflare-design.md

/** Una stanza: 128 bit casuali in base64url, 22 caratteri. */
export const ROOM_ID = /^[A-Za-z0-9_-]{22}$/;

/** L'id di un flusso, scelto dal relay: 64 bit in esadecimale. */
export const STREAM_ID = /^[0-9a-f]{16}$/;

/** La chiave del PC: almeno 32 caratteri base64url, al più 128. */
export const HOST_KEY = /^[A-Za-z0-9_-]{32,128}$/;

export const LIMITS = {
  /** Flussi accoppiati aperti insieme in una stanza. */
  openStreams: 16,
  /** Telefoni che aspettano che il PC accetti. */
  pendingStreams: 4,
  /** Quanto aspetta un telefono che il PC accetti. */
  pendingMs: 15_000,
  /** Un frame più grande chiude il flusso. */
  maxFrameBytes: 1 << 20,
  /** Ogni quanti byte il contatore giornaliero si salva. */
  budgetFlushBytes: 8 << 20,
} as const;

export type Route =
  | { kind: "host"; room: string }
  | { kind: "connect"; room: string }
  | { kind: "accept"; room: string; stream: string }
  | { kind: "health" }
  | { kind: "none" };

/** Il percorso di una richiesta, o "none" per tutto il resto. */
export function routeOf(pathname: string): Route {
  if (pathname === "/" || pathname === "/v1/health") return { kind: "health" };
  const parts = pathname.split("/");
  // ["", "v1", "rooms", room, verb, stream?]
  if (parts.length < 5 || parts[0] !== "" || parts[1] !== "v1" || parts[2] !== "rooms") {
    return { kind: "none" };
  }
  const room = parts[3];
  if (!ROOM_ID.test(room)) return { kind: "none" };
  if (parts.length === 5 && parts[4] === "host") return { kind: "host", room };
  if (parts.length === 5 && parts[4] === "connect") return { kind: "connect", room };
  if (parts.length === 6 && parts[4] === "accept" && STREAM_ID.test(parts[5])) {
    return { kind: "accept", room, stream: parts[5] };
  }
  return { kind: "none" };
}

export type HostKeyVerdict = "first" | "same" | "other";

/**
 * Fiducia al primo uso: il primo PC che si presenta in una stanza ne fissa
 * la chiave (il suo hash). Una chiave diversa dopo è un altro computer.
 */
export function hostKeyVerdict(stored: string | undefined, presented: string): HostKeyVerdict {
  if (stored === undefined) return "first";
  return timingSafeEqual(stored, presented) ? "same" : "other";
}

export type ConnectVerdict = "ok" | "host-offline" | "busy";

/** Se un telefono può aprire un flusso adesso. */
export function connectVerdict(s: {
  hostOnline: boolean;
  open: number;
  pending: number;
  overBudget: boolean;
}): ConnectVerdict | "daily-budget" {
  if (!s.hostOnline) return "host-offline";
  if (s.overBudget) return "daily-budget";
  if (s.pending >= LIMITS.pendingStreams) return "busy";
  if (s.open + s.pending >= LIMITS.openStreams) return "busy";
  return "ok";
}

/** Il contatore dei byte di oggi (giorno UTC, come il piano di Cloudflare). */
export interface Budget {
  day: string;
  bytes: number;
}

export function utcDay(nowMs: number): string {
  return new Date(nowMs).toISOString().slice(0, 10);
}

/** Aggiunge byte al contatore, ricominciando a un giorno nuovo. */
export function addBytes(budget: Budget, bytes: number, nowMs: number): Budget {
  const day = utcDay(nowMs);
  if (budget.day !== day) return { day, bytes };
  return { day, bytes: budget.bytes + bytes };
}

export function overBudget(budget: Budget, limit: number, nowMs: number): boolean {
  return budget.day === utcDay(nowMs) && budget.bytes >= limit;
}

/** Un limite letto dalla configurazione, o quello predefinito. */
export function parseLimit(raw: string | undefined, fallback: number): number {
  const n = Number(raw);
  return Number.isSafeInteger(n) && n > 0 ? n : fallback;
}

/** Il solo messaggio di controllo che il relay manda al PC. */
export function incomingMessage(stream: string): string {
  return JSON.stringify({ t: "incoming", id: stream });
}

/** Confronto senza uscite anticipate: non dice dove due stringhe divergono. */
export function timingSafeEqual(a: string, b: string): boolean {
  let diff = a.length ^ b.length;
  const n = Math.min(a.length, b.length);
  for (let i = 0; i < n; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

export function byteLength(message: string | ArrayBuffer): number {
  return typeof message === "string" ? message.length : message.byteLength;
}
