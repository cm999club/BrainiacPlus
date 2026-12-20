import { describe, expect, it } from "vitest";
import {
  addBytes,
  connectVerdict,
  hostKeyVerdict,
  incomingMessage,
  LIMITS,
  overBudget,
  parseLimit,
  routeOf,
  timingSafeEqual,
  utcDay,
} from "../src/room_logic";

const room = "AbCdEfGhIjKlMnOpQrSt_-";

describe("routeOf", () => {
  it("knows the three room routes", () => {
    expect(routeOf(`/v1/rooms/${room}/host`)).toEqual({ kind: "host", room });
    expect(routeOf(`/v1/rooms/${room}/connect`)).toEqual({ kind: "connect", room });
    expect(routeOf(`/v1/rooms/${room}/accept/0123456789abcdef`)).toEqual({
      kind: "accept",
      room,
      stream: "0123456789abcdef",
    });
  });

  it("answers health on / and /v1/health", () => {
    expect(routeOf("/").kind).toBe("health");
    expect(routeOf("/v1/health").kind).toBe("health");
  });

  it("refuses malformed rooms, streams and extra segments", () => {
    for (const path of [
      "/v1/rooms/short/host",
      `/v1/rooms/${room}x/host`,
      `/v1/rooms/${room}/host/extra`,
      `/v1/rooms/${room}/accept/0123456789ABCDEF`,
      `/v1/rooms/${room}/accept/0123`,
      `/v1/rooms/${room}/other`,
      `/v2/rooms/${room}/host`,
      `/v1/rooms/${room.slice(0, 21)}%2F/host`,
      "//v1/rooms",
    ]) {
      expect(routeOf(path).kind, path).toBe("none");
    }
  });
});

describe("hostKeyVerdict", () => {
  it("trusts the first host, then only the same key", () => {
    expect(hostKeyVerdict(undefined, "aa")).toBe("first");
    expect(hostKeyVerdict("aa", "aa")).toBe("same");
    expect(hostKeyVerdict("aa", "ab")).toBe("other");
    expect(hostKeyVerdict("aa", "aaa")).toBe("other");
  });
});

describe("connectVerdict", () => {
  const base = { hostOnline: true, open: 0, pending: 0, overBudget: false };
  it("needs the PC online", () => {
    expect(connectVerdict({ ...base, hostOnline: false })).toBe("host-offline");
  });
  it("stops at the daily budget", () => {
    expect(connectVerdict({ ...base, overBudget: true })).toBe("daily-budget");
  });
  it("caps waiting and open streams", () => {
    expect(connectVerdict({ ...base, pending: LIMITS.pendingStreams })).toBe("busy");
    expect(connectVerdict({ ...base, open: LIMITS.openStreams })).toBe("busy");
    expect(connectVerdict({ ...base, open: LIMITS.openStreams - 1 })).toBe("ok");
  });
});

describe("budget", () => {
  const day1 = Date.UTC(2026, 11, 8, 23, 59);
  const day2 = Date.UTC(2026, 11, 9, 0, 1);
  it("adds within a UTC day and restarts the next one", () => {
    let b = addBytes({ day: "", bytes: 0 }, 10, day1);
    b = addBytes(b, 5, day1);
    expect(b).toEqual({ day: utcDay(day1), bytes: 15 });
    expect(addBytes(b, 3, day2)).toEqual({ day: utcDay(day2), bytes: 3 });
  });
  it("is over only on the same day", () => {
    const b = { day: utcDay(day1), bytes: 100 };
    expect(overBudget(b, 100, day1)).toBe(true);
    expect(overBudget(b, 101, day1)).toBe(false);
    expect(overBudget(b, 100, day2)).toBe(false);
  });
  it("reads limits defensively", () => {
    expect(parseLimit("2048", 1)).toBe(2048);
    expect(parseLimit("-1", 7)).toBe(7);
    expect(parseLimit("abc", 7)).toBe(7);
    expect(parseLimit(undefined, 7)).toBe(7);
  });
});

describe("messages", () => {
  it("tells the PC which stream to accept", () => {
    expect(JSON.parse(incomingMessage("0123456789abcdef"))).toEqual({
      t: "incoming",
      id: "0123456789abcdef",
    });
  });
  it("compares without early exit semantics", () => {
    expect(timingSafeEqual("abc", "abc")).toBe(true);
    expect(timingSafeEqual("abc", "abd")).toBe(false);
    expect(timingSafeEqual("", "")).toBe(true);
  });
});
