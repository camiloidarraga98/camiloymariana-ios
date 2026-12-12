import {DatabaseSync} from 'node:sqlite';
import {readFileSync} from 'node:fs';
export function localEnv({catalogOnly = false} = {}) {
  const db = new DatabaseSync(':memory:');
  db.exec(readFileSync(new URL('../drizzle/0000_shared_catalog.sql',import.meta.url),'utf8'));
  if (!catalogOnly) db.exec(readFileSync(new URL('../drizzle/0001_shopping_list.sql',import.meta.url),'utf8'));
  return {DB:{batch(statements){
    db.exec('BEGIN');
    try {
      const results = statements.map(statement => statement.run());
      db.exec('COMMIT');
      return results;
    } catch (error) {
      db.exec('ROLLBACK');
      throw error;
    }
  },prepare(sql){
    let args=[];
    const api={
      bind(...params){args=params;return api;},
      all(){return {results:db.prepare(sql).all(...args)};},
      first(){return db.prepare(sql).get(...args)??null;},
      run(){return {meta:{changes:db.prepare(sql).run(...args).changes}};},
    };
    return api;
  }}};
}

// SQLite Durable Object adapter for the preview and isolated tests.
export function localStorageSQL() {
  const db=new DatabaseSync(':memory:');
  let alarm;
  return {
    sql:{exec(sql,...values) {
      if (sql.trim().startsWith('CREATE ')) { db.exec(sql); return; }
      const rows=db.prepare(sql).all(...values);
      return {toArray:()=>rows};
    }},
    getAlarm:async()=>alarm,
    setAlarm:async time=>{alarm=time;},
    transactionSync(fn) {
      db.exec('BEGIN');
      try { const value=fn(); db.exec('COMMIT'); return value; }
      catch (error) { db.exec('ROLLBACK'); throw error; }
    }
  };
}
