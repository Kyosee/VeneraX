import test from 'node:test';
import assert from 'node:assert/strict';
import {parsePairing, seal, receipt, decodeSyncCode, validateWebdav} from './pairing.mjs';

const encoder = new TextEncoder();
const bytes = Uint8Array.from({length: 32}, (_, index) => index);
const code = `venera://tv/1?ip=192.168.1.50&port=32000#${Buffer.from(bytes).toString('base64url')}`;
const pairing = parsePairing(code);
const key = await crypto.subtle.importKey('raw', bytes, 'AES-GCM', false, ['encrypt', 'decrypt']);

test('pairing accepts only literal private IPv4 endpoints and a full key', () => {
  assert.equal(pairing.endpoint, 'http://192.168.1.50:32000/settings');
  for (const address of ['127.0.0.1', '8.8.8.8', '192.168.1.999', '192.168.1.01', 'localhost', '169.254.169.254', '172.32.0.1']) {
    assert.throws(() => parsePairing(code.replace('192.168.1.50', address)));
  }
  assert.throws(() => parsePairing(code.replace('32000', '80')));
  assert.throws(() => parsePairing(code.slice(0, -8)));
});

test('settings use randomized authenticated encryption and bind receipts to each request', async () => {
  const settings = {webdav: {url: 'https://dav.example.invalid/books', user: 'fixture', pass: 'fixture-only'}};
  const first = await seal(pairing, settings);
  const second = await seal(pairing, settings);
  assert.notDeepEqual(first.body, second.body);
  assert.equal(Buffer.from(first.body).includes(Buffer.from('fixture-only')), false);
  const decrypted = await crypto.subtle.decrypt({name: 'AES-GCM', iv: first.body.slice(0, 12), additionalData: encoder.encode('settings')}, key, first.body.slice(12));
  assert.deepEqual(JSON.parse(new TextDecoder().decode(decrypted)), {id: first.id, settings});
  const nonce = crypto.getRandomValues(new Uint8Array(12));
  const ciphertext = await crypto.subtle.encrypt({name: 'AES-GCM', iv: nonce, additionalData: encoder.encode('receipt')}, key, encoder.encode(JSON.stringify({id: first.id, accepted: true})));
  const result = new Uint8Array([...nonce, ...new Uint8Array(ciphertext)]);
  assert.equal(await receipt(pairing, result, first.id), true);
  await assert.rejects(receipt(pairing, result, second.id));
  result[result.length - 1] ^= 1;
  await assert.rejects(receipt(pairing, result, first.id));
});

test('existing mobile sync QR decodes using its PIN only on the client', async () => {
  const salt = crypto.getRandomValues(new Uint8Array(16));
  const nonce = crypto.getRandomValues(new Uint8Array(12));
  const seed = await crypto.subtle.importKey('raw', encoder.encode('123456'), 'PBKDF2', false, ['deriveKey']);
  const derived = await crypto.subtle.deriveKey({name: 'PBKDF2', hash: 'SHA-256', salt, iterations: 200000}, seed, {name: 'AES-GCM', length: 256}, false, ['encrypt']);
  const config = {url: 'https://dav.example.invalid/books', user: 'fixture', pass: 'fixture-only', autoSync: false, disableSyncFields: 'readingStatistics'};
  const cipher = await crypto.subtle.encrypt({name: 'AES-GCM', iv: nonce}, derived, encoder.encode(JSON.stringify(config)));
  const blob = Buffer.concat([salt, nonce, new Uint8Array(cipher)]).toString('base64url');
  assert.deepEqual(await decodeSyncCode(`venera://sync?v=1&d=${blob}`, '123456'), config);
  await assert.rejects(decodeSyncCode(`venera://sync?v=1&d=${blob}`, '654321'), /wrongPin/);
  await assert.rejects(decodeSyncCode(`venera://sync?v=2&d=${blob}`, '123456'));
});

test('WebDAV requires HTTPS without credentials or fragments in its URL', () => {
  for (const url of ['http://dav.example.invalid/', 'https://name:pass@dav.example.invalid/', 'https://dav.example.invalid/#key', 'file:///tmp/file']) {
    assert.throws(() => validateWebdav({url, user: 'fixture', pass: 'fixture-only'}));
  }
});
