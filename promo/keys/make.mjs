import {createRequire} from 'node:module';
import fs from 'node:fs';
const sharp=createRequire(import.meta.url)('sharp');
const glyphs=[
'<path fill="none" stroke="white" stroke-width="19" stroke-linejoin="round" d="M256 129L119 271h70v109h134V271h70Z"/>',
'<path d="M199 199H158a41 41 0 1 1 41-41V354a41 41 0 1 1-41-41H354a41 41 0 1 1-41 41V158a41 41 0 1 1 41 41H199" fill="none" stroke="white" stroke-width="23" stroke-linecap="round" stroke-linejoin="round"/>',
'<g transform="translate(92 82) scale(3.36 3.36)"><path d="M7 46Q6 49 13 52L86 85Q94 89 92 80L61 25Q59 21 55 21L46 24L69 66L28 38Z" transform="translate(0 100) scale(1 -1)"/><path opacity=".75" d="M30 34L64 58L43 21L28 14Q24 12 24 18Z" transform="translate(0 100) scale(1 -1)"/></g>',
'<path d="M161 138h46l49 82 50-82h45l-72 110 78 126h-46l-55-94-56 94h-46l79-125z"/>',
'<path d="M149 138h43l64 190 64-190h43l-85 236h-44z"/>',
'<path d="M190 138h40v201h107v35H190z"/>'
];
for(let i=0;i<glyphs.length;i++){
 const bytes = await sharp(Buffer.from('<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" fill="white"><rect width="512" height="512" fill="black"/>'+glyphs[i]+'</svg>')).greyscale().raw().toBuffer();fs.writeFileSync('key'+i+'.bin',bytes);
}
