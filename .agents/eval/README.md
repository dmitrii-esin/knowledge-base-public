# Query golden set

Tooling fixtures for `/wiki-eval`. Not wiki knowledge. Query stays scoped to `wiki/`; these files are never an answer source.

`query-golden/cases.json` holds real questions, expected `wiki/` paths, and greppable claim strings. The checker is `.agents/tools/check-eval-faithfulness.py` (lexical only; no embeddings). `./bin/kb check` runs `--check-cases` on every push, so a wiki edit that drops a golden claim fails CI; `bin/kb-smoke-test.sh` test 6d proves a stale case fails; `./bin/kb-smoke-eval.sh` is the isolated regression of the scorer.

Add a case when a real query misses or a playbook change needs a holdout. Keep claims short exact substrings from the cited files.
