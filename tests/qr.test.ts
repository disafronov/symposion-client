import { describe, expect, it } from "vitest";
import { renderQrSvg } from "../src/qr";

describe("renderQrSvg", () => {
  it("renders an inline SVG QR code for an invite URL", async () => {
    const svg = await renderQrSvg("https://client.test/join/invite-1");
    expect(svg).toContain("<svg");
    expect(svg).toContain("</svg>");
    expect(svg).not.toContain("<script");
  });
});
