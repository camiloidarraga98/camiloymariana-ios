import {readFile,writeFile,mkdir} from 'node:fs/promises';
const assets={};
for (const [file,type] of Object.entries({
 'index.html':'text/html; charset=utf-8','styles.css':'text/css; charset=utf-8',
 'productos.js':'text/javascript; charset=utf-8','mercado.js':'text/javascript; charset=utf-8',
 'mercado-edicion.js':'text/javascript; charset=utf-8','identidad/identidad.css':'text/css; charset=utf-8',
 'en-vivo.js':'text/javascript; charset=utf-8','compras.js':'text/javascript; charset=utf-8',
 'configuracion.js':'text/javascript; charset=utf-8','avisos.js':'text/javascript; charset=utf-8',
 'identidad/marca.svg':'image/svg+xml; charset=utf-8',
})) assets['/'+file]=[type,await readFile(new URL('../dist/'+file,import.meta.url),'utf8')];
for (const file of ['identidad/mercado.webp', 'identidad/categorias.webp']) {
  assets['/'+file]=['image/webp',await readFile(new URL('../dist/'+file,import.meta.url),'base64')];
}
const baseCode=assets['/productos.js'][1].replace(/^export const aisles\s*=\s*/,'const baseAisles=');
const listSchema = await readFile(new URL('../drizzle/0001_shopping_list.sql', import.meta.url), 'utf8');
const purchaseSchema = await readFile(new URL('../drizzle/0002_purchases.sql', import.meta.url), 'utf8');
const purchaseMigration = purchaseSchema.trim().split(/;[ \t]*(?:\r?\n|$)/).map(sql => sql.trim()).filter(Boolean);
const listMigration = listSchema.trim().split(/;[ \t]*(?:\r?\n|$)/).map(sql => sql.trim()).filter(Boolean);
const extras=await Promise.all(['settings.mjs','push.mjs'].map(file=>readFile(new URL(file,import.meta.url),'utf8')));
const module=(await readFile(new URL('./index.mjs',import.meta.url),'utf8')).replace(/^import[^\n]*\n/,'');
await mkdir(new URL('../dist/server/',import.meta.url),{recursive:true});
await writeFile(new URL('../dist/server/index.js',import.meta.url),baseCode+'\nconst staticFiles='+JSON.stringify(assets)+';\nconst listMigration='+JSON.stringify(listMigration)+';\nconst purchaseMigration='+JSON.stringify(purchaseMigration)+';\n'+[module,...extras].join('\n'));
