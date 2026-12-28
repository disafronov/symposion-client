import { describe, expect, it } from "vitest";
import { extractInviteCode, parseRoute } from "../src/routing";

describe("parseRoute", () => {
  it("parses the client routes", () => {
    expect(parseRoute("/")).toEqual({ name: "home" });
    expect(parseRoute("/join/code-1")).toEqual({ name: "join", code: "code-1" });
    expect(parseRoute("/join/a%2Fb")).toEqual({ name: "join", code: "a/b" });
    expect(parseRoute("/tables/table-1")).toEqual({ name: "table", id: "table-1" });
    expect(parseRoute("/tables/table-1/extra")).toEqual({ name: "not_found" });
    expect(parseRoute("/unknown")).toEqual({ name: "not_found" });
  });

  it("tolerates malformed percent-encoding", () => {
    expect(parseRoute("/join/%E0%A4%A")).toEqual({ name: "join", code: "%E0%A4%A" });
  });
});

describe("extractInviteCode", () => {
  it("accepts a bare code", () => {
    expect(extractInviteCode("  invite-1  ")).toBe("invite-1");
  });

  it("extracts a code from absolute and relative invite links", () => {
    expect(extractInviteCode("https://client.test/join/invite-1")).toBe("invite-1");
    expect(extractInviteCode("https://client.test/join/a%2Fb?source=qr")).toBe("a/b");
    expect(extractInviteCode("/join/invite-1/")).toBe("invite-1");
  });

  it("rejects empty, whitespace and unrelated URLs", () => {
    expect(extractInviteCode("   ")).toBeNull();
    expect(extractInviteCode("https://client.test/tables/table-1")).toBeNull();
    expect(extractInviteCode("has space")).toBeNull();
    expect(extractInviteCode("bad/code")).toBeNull();
  });
});
