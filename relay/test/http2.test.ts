import { afterAll, beforeAll, expect, test } from "bun:test";
import http2 from "node:http2";
import type { AddressInfo } from "node:net";
import { Http2Transport } from "../src/apns.ts";

let server: http2.Http2Server;
let origin = "";
const seen: { path: string; topic: string; body: string }[] = [];

beforeAll(async () => {
  server = http2.createServer();
  server.on("stream", (stream: http2.ServerHttp2Stream, headers: http2.IncomingHttpHeaders) => {
    let body = "";
    stream.setEncoding("utf8");
    stream.on("data", (chunk: string) => (body += chunk));
    stream.on("end", () => {
      seen.push({ path: String(headers[":path"]), topic: String(headers["apns-topic"]), body });
      const gone = String(headers[":path"]).endsWith("/dead");
      stream.respond({ ":status": gone ? 410 : 200, "apns-id": "id-1" });
      stream.end(gone ? '{"reason":"Unregistered"}' : "");
    });
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  origin = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});

afterAll(() => {
  server.close();
});

test("Http2Transport multiplexes requests over one connection and reads status and body", async () => {
  const transport = new Http2Transport();
  try {
    const request = (path: string) =>
      transport.send({ origin, path, headers: { "apns-topic": "app.linui.ios" }, body: '{"aps":{}}' });
    const [ok, dead] = await Promise.all([request("/3/device/live"), request("/3/device/dead")]);
    expect(ok).toEqual({ status: 200, body: "" });
    expect(dead).toEqual({ status: 410, body: '{"reason":"Unregistered"}' });
    expect(seen).toContainEqual({ path: "/3/device/live", topic: "app.linui.ios", body: '{"aps":{}}' });
  } finally {
    transport.close();
  }
});
