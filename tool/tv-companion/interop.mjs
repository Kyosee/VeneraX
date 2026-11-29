import {parsePairing, seal, receipt} from './pairing.mjs';
let input = '';
for await (const chunk of process.stdin) input += chunk;
const config = JSON.parse(input);
const pairing = parsePairing(config.code.replace('127.0.0.1', '192.168.1.50'));
const message = await seal(pairing, {readerMode: 'galleryRightToLeft', autoPageTurningInterval: 7});
const response = await fetch(`http://127.0.0.1:${config.port}/settings`, {
  method: 'POST', body: message.body, headers: {'Origin': 'https://kyosee.github.io', 'Content-Type': 'application/octet-stream'},
});
if (!response.ok) throw new Error(`HTTP ${response.status}`);
const accepted = await receipt(pairing, new Uint8Array(await response.arrayBuffer()), message.id);
process.stdout.write(JSON.stringify({accepted}));
