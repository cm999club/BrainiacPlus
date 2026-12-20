// Fills the node side of the .env parity table
// (test/core/services/cloud/fixtures/dotenv_node_parity.json): node
// dotenv's own parse() of every text, which ProjectEnvFile must read the
// same way (review of cbfefde6). No download: point it at a dotenv package
// already on disk. Run from the repository root:
//
//   node tool/dotenv_node_parity.js <dotenv package dir> test/core/services/cloud/fixtures/dotenv_node_parity.json
//
// A new shape is a new {"id", "text"} in the table; this script fills
// "node" and "dotenv". The texts hold made-up keys only.
'use strict';
const fs = require('fs');
const path = require('path');

const [dotenvDir, table] = process.argv.slice(2);
if (!dotenvDir || !table) {
  console.error('uso: node tool/dotenv_node_parity.js <dotenv> <tabella.json>');
  process.exit(2);
}
const dotenv = require(path.resolve(dotenvDir));
const version = require(path.resolve(dotenvDir, 'package.json')).version;
const data = JSON.parse(fs.readFileSync(table, 'utf8'));
for (const shape of data.shapes) {
  // A Buffer, as dotenv.config() reads a file.
  shape.node = dotenv.parse(Buffer.from(shape.text, 'utf8'));
}
data.dotenv = version;
// Everything past ASCII escaped: a BOM, a no-break space or a line
// separator must show in a diff.
const json = JSON.stringify(data, null, 1).replace(
  /[\u007f-\uffff]/g,
  (c) => '\\u' + c.charCodeAt(0).toString(16).padStart(4, '0'),
);
fs.writeFileSync(table, json + '\n');
console.log(`${data.shapes.length} forme, dotenv ${version}`);
