// Compatibility rules from protocol/PROTOCOL.md: the wire major is fixed by
// the /v1 path and advertised by GET /v1/protocol; consumers pin an exact
// contract release independently and reject incompatible wire versions.

import type { ProtocolInfo } from "./types";

/** Contract release this client is developed and tested against. */
export const PINNED_CONTRACT_RELEASE = "1.0.0";

/** Default wire protocol version implemented by the client. */
export const DEFAULT_WIRE_VERSION = 1;

/** Parsed semantic version of a contract release. */
export interface ContractVersion {
  major: number;
  minor: number;
  patch: number;
}

/** Result of checking a server's protocol advertisement. */
export interface ProtocolCheck {
  compatible: boolean;
  message: string;
}

/** Parse a strict semantic version like 1.2.3 or 1.2.3-rc.1. */
export function parseContractVersion(raw: unknown): ContractVersion | null {
  if (typeof raw !== "string") {
    return null;
  }
  const match = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:[-+][0-9A-Za-z.-]+)?$/.exec(raw.trim());
  if (!match) {
    return null;
  }
  return {
    major: Number(match[1]),
    minor: Number(match[2]),
    patch: Number(match[3]),
  };
}

/**
 * Verify that the server advertises the wire major this client implements.
 * Contract releases within one wire major stay backward compatible, so the
 * exact contract_version is reported but not required to match.
 */
export function checkProtocol(protocol: ProtocolInfo, requiredWireVersion: number): ProtocolCheck {
  if (!Number.isInteger(protocol.wire_version)) {
    return { compatible: false, message: "The server reported an invalid wire protocol version." };
  }
  if (protocol.wire_version !== requiredWireVersion) {
    return {
      compatible: false,
      message: `This client requires wire protocol version ${requiredWireVersion}, but the server advertises ${protocol.wire_version}.`,
    };
  }
  if (!parseContractVersion(protocol.contract_version)) {
    return {
      compatible: false,
      message: `The server reported an unrecognized contract version (${protocol.contract_version || "missing"}).`,
    };
  }
  return {
    compatible: true,
    message: `Wire ${protocol.wire_version}, contract ${protocol.contract_version}`,
  };
}
