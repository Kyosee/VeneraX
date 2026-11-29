const encoder = new TextEncoder();
const decoder = new TextDecoder('utf-8', {fatal: true});

export function fromBase64(value) {
  if (!/^[A-Za-z0-9_-]+={0,2}$/.test(value)) throw new Error('invalidCode');
  return Uint8Array.from(atob(value.replaceAll('-', '+').replaceAll('_', '/')), character => character.charCodeAt(0));
}

function toBase64(bytes) {
  return btoa(String.fromCharCode(...bytes)).replaceAll('+', '-').replaceAll('/', '_');
}

export function parsePairing(value) {
  if (value.length > 1024) throw new Error('invalidCode');
  const uri = new URL(value);
  if (uri.protocol !== 'venera:' || uri.hostname !== 'tv' || uri.pathname !== '/1' || uri.username || uri.password || uri.port) throw new Error('invalidCode');
  const address = uri.searchParams.get('ip') ?? '';
  const pieces = address.split('.');
  const octets = pieces.map(Number);
  if (pieces.length !== 4 || pieces.some(piece => !/^(0|[1-9]\d{0,2})$/.test(piece)) || octets.some(octet => octet > 255)) throw new Error('invalidCode');
  if (!(octets[0] === 10 || octets[0] === 192 && octets[1] === 168 || octets[0] === 172 && octets[1] >= 16 && octets[1] <= 31)) throw new Error('invalidCode');
  const portText = uri.searchParams.get('port') ?? '';
  const port = Number(portText);
  if (!/^\d{4,5}$/.test(portText) || port < 1024 || port > 65535) throw new Error('invalidCode');
  const key = fromBase64(uri.hash.slice(1));
  if (key.length !== 32) throw new Error('invalidCode');
  return {endpoint: `http://${address}:${port}/settings`, address, key};
}

async function cryptKey(bytes) {
  return crypto.subtle.importKey('raw', bytes, 'AES-GCM', false, ['encrypt', 'decrypt']);
}

export async function seal(pairing, settings) {
  const id = toBase64(crypto.getRandomValues(new Uint8Array(16)));
  const plaintext = encoder.encode(JSON.stringify({id, settings}));
  if (plaintext.length > 16000) throw new Error('tooLarge');
  const nonce = crypto.getRandomValues(new Uint8Array(12));
  const encrypted = await crypto.subtle.encrypt({name: 'AES-GCM', iv: nonce, additionalData: encoder.encode('settings'), tagLength: 128}, await cryptKey(pairing.key), plaintext);
  const body = new Uint8Array(12 + encrypted.byteLength);
  body.set(nonce);
  body.set(new Uint8Array(encrypted), 12);
  plaintext.fill(0);
  return {id, body};
}

export async function receipt(pairing, bytes, id) {
  if (bytes.length < 28 || bytes.length > 16384) throw new Error('invalidReceipt');
  const decoded = await crypto.subtle.decrypt({name: 'AES-GCM', iv: bytes.slice(0, 12), additionalData: encoder.encode('receipt'), tagLength: 128}, await cryptKey(pairing.key), bytes.slice(12));
  const result = JSON.parse(decoder.decode(decoded));
  if (result.id !== id || typeof result.accepted !== 'boolean') throw new Error('invalidReceipt');
  return result.accepted;
}

export function validateWebdav(config) {
  if (!config || typeof config.url !== 'string' || typeof config.user !== 'string' || typeof config.pass !== 'string') throw new Error('invalidWebdav');
  const uri = new URL(config.url);
  if (uri.protocol !== 'https:' || uri.username || uri.password || uri.hash || config.url.length > 2048 || config.user.length > 1024 || config.pass.length > 4096) throw new Error('httpsRequired');
  return {url: uri.href, user: config.user, pass: config.pass, autoSync: config.autoSync === true, disableSyncFields: typeof config.disableSyncFields === 'string' ? config.disableSyncFields : ''};
}

export async function decodeSyncCode(raw, pin) {
  if (raw.length > 16384 || !/^\d{6}$/.test(pin)) throw new Error('invalidCode');
  const uri = new URL(raw.trim());
  if (uri.protocol !== 'venera:' || uri.hostname !== 'sync' || uri.searchParams.get('v') !== '1') throw new Error('invalidCode');
  const blob = fromBase64(uri.searchParams.get('d') ?? '');
  if (blob.length < 44 || blob.length > 12000) throw new Error('invalidCode');
  const seed = await crypto.subtle.importKey('raw', encoder.encode(pin), 'PBKDF2', false, ['deriveKey']);
  const key = await crypto.subtle.deriveKey({name: 'PBKDF2', hash: 'SHA-256', salt: blob.slice(0, 16), iterations: 200000}, seed, {name: 'AES-GCM', length: 256}, false, ['decrypt']);
  try {
    const plain = await crypto.subtle.decrypt({name: 'AES-GCM', iv: blob.slice(16, 28), tagLength: 128}, key, blob.slice(28));
    return validateWebdav(JSON.parse(decoder.decode(plain)));
  } catch (error) {
    if (error.message === 'httpsRequired') throw error;
    throw new Error('wrongPin');
  }
}
