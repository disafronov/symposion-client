import { describe, expect, it } from "vitest";
import { buildInviteUrl, ConfigError, readConfig } from "../src/config";

describe("readConfig", () => {
  it("uses defaults when the runtime configuration is absent", () => {
    expect(readConfig({})).toEqual({
      serverUrl: "",
      publicUrl: "",
      wireVersion: 1,
      telegramAuthPath: "/api/v1/auth/telegram",
    });
  });

  it("normalizes base URLs and accepts a string wire version and custom auth path", () => {
    const config = readConfig({
      __SYMPOSION_CONFIG__: {
        serverUrl: " https://server.test/ ",
        publicUrl: "https://client.test///",
        wireVersion: "2",
        telegramAuthPath: " /v1/auth/telegram ",
      },
    });
    expect(config).toEqual({
      serverUrl: "https://server.test",
      publicUrl: "https://client.test",
      wireVersion: 2,
      telegramAuthPath: "/v1/auth/telegram",
    });
  });

  it("rejects invalid wire versions", () => {
    for (const wireVersion of ["abc", "", "0", "1.5", "-1", 0, 1.5]) {
      expect(() => readConfig({ __SYMPOSION_CONFIG__: { wireVersion } })).toThrow(ConfigError);
    }
  });

  it("rejects an invalid Telegram auth path", () => {
    for (const telegramAuthPath of ["v1/auth", "//evil.test/auth", "/bad path", '/bad"path']) {
      expect(() => readConfig({ __SYMPOSION_CONFIG__: { telegramAuthPath } })).toThrow(ConfigError);
    }
  });

  it("rejects unsupported characters and non-string bases", () => {
    expect(() =>
      readConfig({ __SYMPOSION_CONFIG__: { serverUrl: 'https://server.test/?x="y' } }),
    ).toThrow(ConfigError);
    expect(() => readConfig({ __SYMPOSION_CONFIG__: { publicUrl: "bad url" } })).toThrow(ConfigError);
    expect(() =>
      readConfig({ __SYMPOSION_CONFIG__: { serverUrl: 42 as unknown as string } }),
    ).toThrow(ConfigError);
  });
});

describe("buildInviteUrl", () => {
  it("uses the configured public URL and encodes the invitation token", () => {
    expect(buildInviteUrl("https://client.test/", "https://ignored.test", "a/b?c")).toBe(
      "https://client.test/join/a%2Fb%3Fc",
    );
  });

  it("falls back to the page origin", () => {
    expect(buildInviteUrl("", "https://client.test", "token-1")).toBe(
      "https://client.test/join/token-1",
    );
  });
});
