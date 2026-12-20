// Il Worker: instrada ogni stanza al suo Durable Object.
import { routeOf } from "./room_logic";
export { Room } from "./room";

export interface Env {
  ROOMS: DurableObjectNamespace;
  ROOM_DAILY_BYTES?: string;
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const route = routeOf(url.pathname);
    switch (route.kind) {
      case "health":
        return new Response("brainiac-relay v1\n", {
          headers: { "content-type": "text/plain; charset=utf-8" },
        });
      case "none":
        return new Response("not found\n", { status: 404 });
      default: {
        if (request.method !== "GET") return new Response("method\n", { status: 405 });
        const stub = env.ROOMS.get(env.ROOMS.idFromName(route.room));
        return stub.fetch(request);
      }
    }
  },
} satisfies ExportedHandler<Env>;
