import {readFile, lstat} from 'node:fs/promises';
import {createHash} from 'node:crypto';
const expected=[
  [
    "e8c16475dd6e180ef739b18c57d1500e25d869717fa84b6b858044a6057a4ab4",
    "vendor/agent-prompt-bites/package.json"
  ],
  [
    "1915cd889d305b7ae65ad37f1789630566360d6d8e5ef3cf73e10468d9c7cf3a",
    "vendor/agent-prompt-bites/LICENSE"
  ],
  [
    "2c85b5370a8516c32c59c401f7ce470fa5bfb6c1e3fd543e44cf944d910db1c3",
    "vendor/agent-prompt-bites/dist/canonical.d.ts"
  ],
  [
    "e28d9dd892341c704326e86bccea7da0cc57077a56bc43c2c3454f891129ac4f",
    "vendor/agent-prompt-bites/dist/canonical.js"
  ],
  [
    "835342e5a09aa92db05fca91fe2c887eb5d448f42dee8850780cda782c6d1358",
    "vendor/agent-prompt-bites/dist/catalog.d.ts"
  ],
  [
    "f36a160c24621e8b9ccb9baa39dfd96272643c8008c602807b548cf99ac63778",
    "vendor/agent-prompt-bites/dist/catalog.js"
  ],
  [
    "43e818adf60173644896298637f47b01d5819b17eda46eaa32d0c7d64724d012",
    "vendor/agent-prompt-bites/dist/cli.d.ts"
  ],
  [
    "fb8fe10f46ce7ac81ad00f5b929bf1413af000c43504047651b025deb361ed51",
    "vendor/agent-prompt-bites/dist/cli.js"
  ],
  [
    "72d04c1e22d714cf2a5e2d89b6cc52b07f55039c1bb2085d836fc967762891b1",
    "vendor/agent-prompt-bites/dist/errors.d.ts"
  ],
  [
    "556ced926471ea46667af265a304e42470fc7518ef948bd5baa7db9e50a1f37d",
    "vendor/agent-prompt-bites/dist/errors.js"
  ],
  [
    "93b003c34a4ae1440d00847d7972011b39d861870a8c7f8f5f0de8050c5f23ca",
    "vendor/agent-prompt-bites/dist/expand.d.ts"
  ],
  [
    "e3b9d3fc8b70a7e53c9002ada3deae8b7be71f10059bd4bfe46b8b3e92f2147b",
    "vendor/agent-prompt-bites/dist/expand.js"
  ],
  [
    "4c2c176ca91de2ae2104325169339aae28a3c6e1e32c7a7b5bdcaf116c1b5789",
    "vendor/agent-prompt-bites/dist/index.d.ts"
  ],
  [
    "0574c256a509ca64322374d7bbf8a50c0e6d0765910c596e3201de865998c953",
    "vendor/agent-prompt-bites/dist/index.js"
  ],
  [
    "04930d18bd2a56f8b9cfbf4a6cd97ccac75f0c3dd3bb3c063e1d3f49f0a15ef3",
    "vendor/agent-prompt-bites/dist/types.d.ts"
  ],
  [
    "8e609bb71c20b858c77f0e9f90bb1319db8477b13f9f965f1a1e18524bf50881",
    "vendor/agent-prompt-bites/dist/types.js"
  ],
  [
    "7eb4c10a7857b933f06465a13012868a26c9033d5d9d52e2ce1401e5ca3ddc68",
    "vendor/agent-prompt-bites/catalogs/default.json"
  ]
];
for(const [digest,file] of expected){
  const path=new URL('../'+file,import.meta.url);
  if(!(await lstat(path)).isFile() || createHash('sha256').update(await readFile(path)).digest('hex')!==digest)throw Error('Package file changed: '+file);
}
console.log('Verified package files',Object.keys(expected).length);

