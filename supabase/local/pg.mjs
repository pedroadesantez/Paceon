import { PGlite } from '@electric-sql/pglite';
import { postgis } from '@electric-sql/pglite-postgis';
import { pg_trgm } from '@electric-sql/pglite/contrib/pg_trgm';
export const open = (loadDataDir) => PGlite.create({ extensions: { postgis, pg_trgm }, loadDataDir });
