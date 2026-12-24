# Clip hub

A free place to watch, label and credit the coaching clips you save. The clip plays beside its labels, in the platform's own player. No video is ever copied or stored here.

| Path | What it is |
| --- | --- |
| `docs/index.html` | The site. One file, served by GitHub Pages from `/docs` |
| `supabase/001_hub.sql` | Storage and the rules about who can see what |
| `index.html` | The earlier hub that runs inside Claude, kept until everything has moved |
| `test/` | Checks for both, using made-up clips and people |

## Privacy

Saved links, notes and names never belong in this repo. They live in Supabase behind each person's sign-in. The key in `docs/index.html` is the publishable one, meant to be seen. The database rules do the protecting: the web cannot reach the tables, only the `hub_*` functions, and those check who is calling.

## Checks

- `node test/flow.test.js` walks the earlier hub.
- `supabase/test.sql` checks the rules and undoes itself. Run it with `psql` on a throwaway database.
- `node test/site.test.js` walks the site against the same kind of database. Set `PGHOST`, `PGPORT` and `SHOTS` (a folder for screenshots).
