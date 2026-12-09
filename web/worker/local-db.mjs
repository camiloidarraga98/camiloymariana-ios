import {DatabaseSync} from 'node:sqlite';
import {readFileSync} from 'node:fs';
export function localEnv() {
  const db = new DatabaseSync(':memory:');
  db.exec(readFileSync(new URL('../drizzle/0000_shared_catalog.sql',import.meta.url),'utf8'));
  return {DB:{prepare(sql){
    let args=[];
    const stmt=db.prepare(sql);
    const api={
      bind(...params){args=params;return api;},
      all(){return {results:stmt.all(...args)};},
      first(){return stmt.get(...args)??null;},
      run(){return {meta:{changes:stmt.run(...args).changes}};},
    };
    return api;
  }}};
}
