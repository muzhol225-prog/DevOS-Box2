// BOX-02-03: Decision Gateway — Ed25519 signing over the RFC 8785 JCS canonical form.
import { readFileSync } from 'node:fs';
import { createPrivateKey, sign as cryptoSign } from 'node:crypto';
import canonicalize from 'canonicalize';
import { assertValidDecisionPayload, buildCanonicalPayload } from './payload.js';

const SIGNATURE_ALGORITHM = 'ed25519';

// Signs a DECISION payload and returns "ed25519:<base64 signature>:<schema_version>".
export function signDecision(source: Record<string, unknown>, privateKeyPath: string): string {
  assertValidDecisionPayload(source);
  const canonicalPayload = buildCanonicalPayload(source);

  const canonicalJson = canonicalize(canonicalPayload);
  if (canonicalJson === undefined) {
    throw new Error('Failed to canonicalize DecisionPayload');
  }

  const privateKeyPem = readFileSync(privateKeyPath, 'utf8');
  const privateKey = createPrivateKey({ key: privateKeyPem, format: 'pem', type: 'pkcs8' });

  const signature = cryptoSign(null, Buffer.from(canonicalJson, 'utf8'), privateKey);

  return `${SIGNATURE_ALGORITHM}:${signature.toString('base64')}:${canonicalPayload.schema_version}`;
}
