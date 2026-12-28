// QR rendering for invite links; SVG keeps it sharp on mobile screens.

import QRCode from "qrcode";

/** Render an invite URL as an inline SVG QR code. */
export function renderQrSvg(text: string): Promise<string> {
  return QRCode.toString(text, {
    type: "svg",
    margin: 1,
    width: 220,
    errorCorrectionLevel: "M",
  });
}
