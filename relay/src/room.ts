// Una stanza: un PC (il controllo) e i flussi dei telefoni, accoppiati e
// copiati byte per byte. Il contenuto è TLS fra telefono e PC: qui non si
// legge e non si salva niente, si conta solo quanto passa.
//
// API di ibernazione: un PC collegato e fermo non tiene sveglio l'oggetto.
// Lo stato di ogni socket sta nei suoi tag e nell'allegato serializzato.
import { DurableObject } from "cloudflare:workers";
import {
  addBytes,
  type Budget,
  byteLength,
  connectVerdict,
  HOST_KEY,
  hostKeyVerdict,
  incomingMessage,
  LIMITS,
  overBudget,
  parseLimit,
  routeOf,
} from "./room_logic";
import type { Env } from "./index";

type Role = "host" | "phone" | "accept";

interface Attachment {
  role: Role;
  stream?: string;
  since: number;
}

const DEFAULT_DAILY_BYTES = 2 * 1024 * 1024 * 1024;

export class Room extends DurableObject<Env> {
  private budget: Budget | undefined;
  private unsaved = 0;

  async fetch(request: Request): Promise<Response> {
    if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
      return new Response("websocket only\n", { status: 426 });
    }
    const route = routeOf(new URL(request.url).pathname);
    switch (route.kind) {
      case "host":
        return this.host(request);
      case "connect":
        return this.phoneConnect();
      case "accept":
        return this.accept(request, route.stream);
      default:
        return new Response("not found\n", { status: 404 });
    }
  }

  // ---------------------------------------------------------------- host

  private async host(request: Request): Promise<Response> {
    const verdict = await this.checkHostKey(request, true);
    if (verdict !== null) return verdict;
    // Un PC nuovo con la chiave giusta sostituisce quello di prima (rete
    // cambiata, app riavviata): il vecchio socket è morto o lo sarà.
    for (const old of this.ctx.getWebSockets("host")) {
      try {
        old.close(1012, "replaced");
      } catch {
        // Già chiuso.
      }
    }
    const [client, server] = Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(server, ["host"]);
    server.serializeAttachment({ role: "host", since: Date.now() } satisfies Attachment);
    return new Response(null, { status: 101, webSocket: client });
  }

  /** Null se la chiave va bene; altrimenti la risposta di rifiuto. */
  private async checkHostKey(request: Request, mayClaim: boolean): Promise<Response | null> {
    const key = request.headers.get("x-brainiac-host-key") ?? "";
    if (!HOST_KEY.test(key)) return new Response("host key\n", { status: 401 });
    const hash = await sha256(key);
    const stored = await this.ctx.storage.get<string>("hostKeyHash");
    const verdict = hostKeyVerdict(stored, hash);
    if (verdict === "other") return new Response("other host\n", { status: 403 });
    if (verdict === "first") {
      if (!mayClaim) return new Response("no host\n", { status: 403 });
      await this.ctx.storage.put("hostKeyHash", hash);
    }
    return null;
  }

  // ------------------------------------------------------------- connect

  private async phoneConnect(): Promise<Response> {
    const hosts = this.ctx.getWebSockets("host");
    const phones = this.ctx.getWebSockets("phone");
    let pending = 0;
    for (const ws of phones) {
      const a = ws.deserializeAttachment() as Attachment;
      if (a.stream && this.ctx.getWebSockets(`accept:${a.stream}`).length === 0) pending++;
    }
    const verdict = connectVerdict({
      hostOnline: hosts.length > 0,
      open: phones.length - pending,
      pending,
      overBudget: overBudget(await this.loadBudget(), this.dailyLimit(), Date.now()),
    });
    if (verdict !== "ok") {
      const status = verdict === "host-offline" ? 503 : 429;
      return new Response(`${verdict}\n`, { status });
    }
    const stream = randomStreamId();
    const [client, server] = Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(server, ["phone", `phone:${stream}`]);
    server.serializeAttachment({ role: "phone", stream, since: Date.now() } satisfies Attachment);
    // Prima l'allarme, poi l'avviso al PC: quando il PC chiede il flusso
    // tutto lo stato di questo telefono è già scritto.
    await this.armAlarm();
    const message = incomingMessage(stream);
    for (const host of hosts) {
      try {
        host.send(message);
      } catch {
        // Il controllo è caduto: il telefono scadrà in attesa.
      }
    }
    return new Response(null, { status: 101, webSocket: client });
  }

  // -------------------------------------------------------------- accept

  private async accept(request: Request, stream: string): Promise<Response> {
    const verdict = await this.checkHostKey(request, false);
    if (verdict !== null) return verdict;
    const phone = this.ctx.getWebSockets(`phone:${stream}`)[0];
    if (!phone) return new Response("no such stream\n", { status: 404 });
    if (this.ctx.getWebSockets(`accept:${stream}`).length > 0) {
      return new Response("already accepted\n", { status: 409 });
    }
    const [client, server] = Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(server, ["accept", `accept:${stream}`]);
    server.serializeAttachment({ role: "accept", stream, since: Date.now() } satisfies Attachment);
    // Il ClientHello del telefono è arrivato prima del PC: parte adesso,
    // prima di ogni altro byte (i socket accettati mettono in coda).
    await this.releaseEarly(stream, server);
    return new Response(null, { status: 101, webSocket: client });
  }

  // ------------------------------------------------------------ messages

  async webSocketMessage(ws: WebSocket, message: string | ArrayBuffer): Promise<void> {
    const a = ws.deserializeAttachment() as Attachment;
    if (a.role === "host") {
      // Il controllo porta solo i ping del PC.
      if (typeof message === "string" && message === "ping") ws.send("pong");
      return;
    }
    if (typeof message === "string") {
      // Su un flusso passa solo binario: il testo non ha significato.
      this.closePair(a.stream!, 1003, "binary only");
      return;
    }
    if (byteLength(message) > LIMITS.maxFrameBytes) {
      this.closePair(a.stream!, 1009, "frame too big");
      return;
    }
    const partner = this.partnerOf(a);
    if (!partner) {
      // Il telefono ha parlato prima che il PC accettasse: è il ClientHello
      // del TLS. Non si butta: lo si tiene finché arriva il PC.
      if (a.role === "phone") await this.holdEarly(a.stream!, message);
      return;
    }
    await this.count(byteLength(message));
    if (overBudget(this.budget!, this.dailyLimit(), Date.now())) {
      this.closePair(a.stream!, 1013, "daily-budget");
      return;
    }
    try {
      partner.send(message);
    } catch {
      this.closePair(a.stream!, 1011, "partner gone");
    }
  }

  async webSocketClose(ws: WebSocket, code: number, reason: string): Promise<void> {
    const a = ws.deserializeAttachment() as Attachment;
    if (a.role === "host") {
      // Senza PC i telefoni in attesa non hanno a chi andare; quelli già
      // accoppiati restano finché il loro flusso vive.
      return;
    }
    this.closePair(a.stream!, code === 1005 || code === 1006 ? 1000 : code, reason);
    await this.flushBudget();
  }

  async webSocketError(ws: WebSocket): Promise<void> {
    const a = ws.deserializeAttachment() as Attachment;
    if (a.stream) this.closePair(a.stream, 1011, "error");
  }

  /** Chiude i telefoni rimasti in attesa troppo a lungo. */
  async alarm(): Promise<void> {
    const now = Date.now();
    let waiting = false;
    for (const ws of this.ctx.getWebSockets("phone")) {
      const a = ws.deserializeAttachment() as Attachment;
      if (this.ctx.getWebSockets(`accept:${a.stream}`).length > 0) continue;
      if (now - a.since >= LIMITS.pendingMs) {
        this.closePair(a.stream!, 1013, "host did not accept");
      } else {
        waiting = true;
      }
    }
    if (waiting) await this.armAlarm();
  }

  // ------------------------------------------------------------- helpers

  private partnerOf(a: Attachment): WebSocket | undefined {
    const tag = a.role === "phone" ? `accept:${a.stream}` : `phone:${a.stream}`;
    return this.ctx.getWebSockets(tag)[0];
  }

  /** Byte del telefono arrivati prima del PC, al più 64 KiB. */
  private async holdEarly(stream: string, message: ArrayBuffer): Promise<void> {
    const key = `early:${stream}`;
    const held = (await this.ctx.storage.get<ArrayBuffer[]>(key)) ?? [];
    const size = held.reduce((n, b) => n + b.byteLength, 0) + message.byteLength;
    if (size > 64 * 1024) {
      this.closePair(stream, 1009, "too early");
      return;
    }
    held.push(message);
    await this.ctx.storage.put(key, held);
  }

  /** Consegna al PC i byte tenuti da parte, una volta sola. */
  private async releaseEarly(stream: string, accept: WebSocket): Promise<void> {
    const key = `early:${stream}`;
    const held = await this.ctx.storage.get<ArrayBuffer[]>(key);
    if (!held) return;
    await this.ctx.storage.delete(key);
    for (const chunk of held) {
      await this.count(chunk.byteLength);
      accept.send(chunk);
    }
  }

  private closePair(stream: string, code: number, reason: string): void {
    for (const tag of [`phone:${stream}`, `accept:${stream}`]) {
      for (const ws of this.ctx.getWebSockets(tag)) {
        try {
          ws.close(safeCode(code), reason.slice(0, 120));
        } catch {
          // Già chiuso.
        }
      }
    }
    void this.ctx.storage.delete(`early:${stream}`);
  }

  private dailyLimit(): number {
    return parseLimit(this.env.ROOM_DAILY_BYTES, DEFAULT_DAILY_BYTES);
  }

  private async loadBudget(): Promise<Budget> {
    if (!this.budget) {
      this.budget = (await this.ctx.storage.get<Budget>("budget")) ?? { day: "", bytes: 0 };
    }
    return this.budget;
  }

  private async count(bytes: number): Promise<void> {
    this.budget = addBytes(await this.loadBudget(), bytes, Date.now());
    this.unsaved += bytes;
    if (this.unsaved >= LIMITS.budgetFlushBytes) await this.flushBudget();
  }

  private async flushBudget(): Promise<void> {
    if (!this.budget || this.unsaved === 0) return;
    this.unsaved = 0;
    await this.ctx.storage.put("budget", this.budget);
  }

  private async armAlarm(): Promise<void> {
    const current = await this.ctx.storage.getAlarm();
    if (current === null) await this.ctx.storage.setAlarm(Date.now() + LIMITS.pendingMs);
  }
}

/** I codici che una chiusura può portare: 1000 e 3000–4999, più quelli noti. */
function safeCode(code: number): number {
  if (code === 1000 || (code >= 1001 && code <= 1003) || (code >= 1007 && code <= 1014)) {
    return code;
  }
  if (code >= 3000 && code <= 4999) return code;
  return 1000;
}

function randomStreamId(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(8));
  return [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
}

async function sha256(text: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}
