# Vendored QR encoder

`qrcode.js` bundles the MIT-licensed QRCode for JavaScript implementation by
Kazuhiko Arase (via the vendored copy in npm's `qrcode-terminal` package).
It is loaded by the custom Web shell (`/qrcode.js`) and called through
`window.SymposionQRCode` to render invite links as PNG data URLs. See
`LICENSE` for attribution.
