# pg_gaps roadmap

The single plan file.  Each phase has a goal, what it delivers, and what
must be true before it counts as done.  Status lives here and nowhere else:
when an item closes, collapse it to one line and put the detail in
CHANGELOG.md.  Do not start a second plan file.

doc/DESIGN.md holds the design these phases build; section references
like [W11 4.2] point at the BayesStore thesis it cites.

---

## Decisions needed before Phase 1

Each has a recommendation.  None blocks Phase 0, which is done.

| # | question | recommendation | why |
|---|---|---|---|
| Q1 | Build the CRF / information-extraction half of BayesStore (thesis ch. 5-7), or only the first-order Bayesian network half (the VLDB'08 paper)? | **Both, FOBN first.** CRF is Phase 7. | The two share the data model and catalog, and the CRF half has the query-driven inference that made BayesStore fast. Doing FOBN first gets a useful extension (imputation with correlations) before the larger CRF work. |
| Q2 | Declare models through SQL functions, or a small text DSL parsed into the catalog? | **Functions** (`gaps.add_factor(...)`). | No parser to write, fuzz and maintain; arguments are typed and validated by the server; pg_dump of the catalog tables is the export format. A DSL can come later as sugar over the same functions. |
| Q3 | How to store a probabilistic attribute's domain? | **`text[]` of the type's output form, plus the type as `regtype`**, converted with the type's input function once per query. | A user table cannot have an `anyarray` column. Requiring an enum type is cleaner but forces a schema change on the user's table, which defeats "point it at the table you have". Type OIDs do not survive dump and restore; a type name does. |
| Q4 | Supported PostgreSQL majors? | **17, 18, 19** (as pg_fts). | 17 is the oldest still widely deployed with the APIs we need. `dev/regress.sh` needs 18 (`extension_control_path`); the flake gates 17. |
| Q5 | Use pgmpy (Python) as an independent oracle in tests? | **Yes, as its own flake check**, never in `make installcheck`. | An oracle we wrote ourselves shares our misreadings of the math. pgmpy 1.1.2 is in nixpkgs. Keeping it out of PGXS keeps distro builds Python-free. |
| Q6 | Where is the canonical repository? | **Codeberg** (gregburd/pg_gaps), mirrored to GitHub (gburd/pg_gaps). | Decided 2026-11-20.  CI: Woodpecker on Codeberg, Actions on GitHub, both through `ci/pgdg.sh`; releases and PGXN from the GitHub workflow. |
| Q7 | Name, schema, license. | `pg_gaps`, schema `gaps`, PostgreSQL License. | Matches pg_fts. Schema is fixed (`relocatable = false`) because the catalog tables reference each other. |
| Q8 | One call per whole query, or a derived-model handle so calls chain (`select_rows(...)` feeding a later `marginals(...)`)? | **One call per query for now.** | BayesStore operators return a relation _and_ a model, and the next operator needs both (DESIGN.md, Principle 1). Composing marginals in SQL silently assumes independence. A handle needs a lifetime, an owner and invalidation rules; design it when a user needs chaining, not before. |

---

## Phase 0: foundations (done 2026-11-18)

- PGXS `Makefile` with the control file as the single source of the
  version, VPATH (out-of-tree) builds, and `make check-ascii`.
- Module stub `src/pg_gaps.c` (magic block; `PG_MODULE_MAGIC_EXT` on 18+).
- Empty install script, one regression test that installs the extension
  and loads the library.  Verified it fails when the magic block is removed.
- Nix flake: packages and `installcheck-pg{17,18,19}` checks, built with
  nixpkgs' `postgresqlBuildExtension`; dev shell; `ascii` check.
  `nix flake check` green on 17.12, 18.7 and 19.0 (19.0 built from the
  REL_19_0 tag, since nixpkgs still packages 19rc2), zero compiler
  warnings.  PGDG 17.12, 18.7 and 19.0 on Fedora 44 with gcc 16 and
  `-Werror` pass `dev/qualify-pgdg.sh`.
- `dev/regress.sh`: out-of-tree build plus a throwaway cluster, under
  `/scratch`, nothing written to the source tree.
- GitHub Actions: pgdg gcc build with `-Werror` + regress on 17/18/19,
  and the flake check.  Written and linted (actionlint); **never run**,
  because the repository has no remote yet.
- `AGENTS.md`, this file, `doc/DESIGN.md`, `CONTRIBUTING.md`, `README.md`.

## Status, 2026-11-21

Phases 1, 2 and 3 are built, plus what pg.ddx.io's qualification asked
for (their report of 2026-11-21): per-cell Dirichlet priors and EM in
`learn_cpts`, `marginals`/`impute` restricted to some entities, models
over views and foreign tables, binned numeric attributes, parameterised
factors (logistic, noisy-OR) with aggregating parent slots, and
composite models that ground several member networks as one.  Open:
canonical stripe constants (a catalog change), the rest of the grounding
cost (Phase 6), and fitting parameterised factors.  Gated on PG 17.12,
18.7 and 19.0 (nixpkgs with clang; PGDG on Debian trixie and Fedora 44
with gcc and `-Werror`).  Public at codeberg.org/gregburd/pg_gaps (mirror
github.com/gburd/pg_gaps).  0.1.0 released 2026-11-22 on PGXN, GitHub and
Codeberg (one zip, sha256 38bc3353...e5f4).

| phase | item | status |
|---|---|---|
| 1 | catalog, triggers, row-level security, declaration functions | done (`sql/catalog.sql`) |
| 1 | data-dependent validity: coverage, mappings total, evidence consistent, cycles | done (`sql/infer.sql`) |
| 1 | the dependency-graph check before grounding [W11 3.3.2] | done: `gaps.validate`, sound from the predicates alone, no lineage trace; grounding keeps gx_check (`sql/validate.sql`, 500 random models, row and coarse entities); one review, its 4 counterexamples fixed; re-review's two cost holes fixed (only qual-named columns examined; at most 20000 parent slots), worst measured model under 7 s |
| 1 | store `stripe_qual` constants in canonical form (cast to the column type and back at `add_stripe_qual`) | **open**: constants are text cast at use, so a model over `timestamptz`, `date`, `interval` or `money` columns means different things under different TimeZone, DateStyle, IntervalStyle or lc_monetary; `validate` refuses to reason about those types meanwhile. Catalog change |
| 1 | `pg_dump` / restore test | done (`test/dump`; in the flake, CI and `dev/qualify-pgdg.sh`; fails if one config table is not registered) |
| 1 | dropped or altered table names the change | done: rename, type change and drop each refused with the name (`test/dump`) |
| 2 | engine: exact inference, bucket tree, log space, bounds, sharing | done; brute-force oracle, closed forms, allocation failure (`test/engine`); two independent reviews |
| 2 | `marginals`, `impute`, `learn_cpts` | done (`sql/infer.sql`, `sql/learn.sql`) |
| 2 | per-cell Dirichlet priors for `learn_cpts`, `cpt_rows` | done: `gaps.factor.prior`, `set_prior`; posterior mean per parent row, exact to 1e-12 against the closed form including pg.ddx.io's Beta(8.70, 191.30) cell; validated in the trigger and at grounding; kept by dump and restore (`sql/learn.sql`, `test/dump`) |
| 2 | EM for `learn_cpts` with missing values (pg.ddx.io Gap 2) | done: `learn_cpts(..., method => 'em', max_iterations, tol)`, MAP-EM with the factor's prior, grounded once.  E-step `gx_expected_counts` (family posteriors off the bucket tree, shared components) against brute force to 1e-12 (counts) and 1e-10 (loglik) on 40,000 random cases a run (`test/engine`); the loop against an EM built on pgmpy's VariableElimination to 1e-9 on 200 models, 97 with a missing parent of an observed child (`test/pgmpy/em.py`); t5's case by hand and the objective's climb (`sql/em.sql`).  Exact only: no sampled E-step, a too-large component is an `ERROR`.  `learn_cpts` 'counts' is linear, 0.84 s at 40,800 rows (was 7.8 min) (`bench/RESULTS_LEARN_2026-11-21.md`).  Stopping (pg.ddx.io round two N2): `tol` is absolute on the CPT cells, per factor, from the rate of its last three steps (never the first M-step's jump), and `last_change` reports the objective's last change; the default puts the cells within 1e-6 of the fixed point, 78 iterations at 20,000 rows (2.9 s) where the earlier relative rule stopped after 11 at 3.6e-3; on the review's probes it stops within 1.05x tol or reports `converged` false (`bench/RESULTS_EM_CONVERGENCE_2026-11-22.md`, `sql/em.sql`) |
| 2 | frozen factors, `drop_factor`, lineage (pg.ddx.io round two N4, note 3 A4 and A10) | done: `gaps.set_frozen` (`factor.frozen`): `learn_cpts` keeps the CPT bit for bit by counts and EM, EM's E-step uses it and its objective (unfrozen factors) still climbs, the learned factor is the fixed point of its own M-step with the frozen one held, row method 'fixed (frozen)'.  `gaps.drop_factor` removes a factor and leaves its attribute and stripes (grounding reports uncovered values until a replacement is added); with `cascade => true` also the attribute or stripe nothing else uses (refused while another factor, a hidden composite's included, has a parent over it), leaving the caller's constraint mode alone.  Adding a child to a learned model and fitting only it.  `model.parent`, `model.note`, `set_lineage`.  Dump and restore keep frozen and lineage (`sql/lifecycle.sql`, `test/dump`) |
| 2 | pgmpy cross-check | done: 2,647 to 2,762 marginals per run agree to 1e-9 (`test/pgmpy`, flake check `pgmpy`) |
| 2 | sharing measured with A/A | done: 1.6-2.2x on inference (`bench/RESULTS_SHARING_2026-11-19.md`) |
| 2 | parameterised factors, `logistic` and `noisy_or` (pg.ddx.io Gap 5) | done: `gaps.factor.kind`, `params`; each instance's table computed at grounding over its missing parents, observed ones folded in, so 15 observed five-valued inputs give a one-row table; validated in the trigger and at grounding; fixed in `learn_cpts` and EM (EM learns the CPT factors around a fixed noisy-OR or logistic, checked as a fixed point of its own M-step); `cpt_rows` computes their table; `validate` and the row estimate treat them like CPTs.  Equal to the dense CPT from the same formula to 1e-12 on 200 random models (`sql/param.sql`), in the engine on 20,000 random instances (`test/engine`), and through pgmpy (`test/pgmpy`, which now draws them).  Tables are log CPTs with a per-value log offset (`cpt_lscale`), so many observed parents lose no precision: closed forms at 800 to 10,000 observed e-mails (noisy-OR p .6 and .99, logistic scores to 1e4) match to 1e-12 for marginals and log P(evidence) (`test/engine`, `sql/extreme.sql`), where the plain-double fold returned 0.400 for 0.4118; an entry that should be positive but is not representable is an `ERROR` naming the factor.  Learning their parameters is deferred |
| 2 | aggregating parent slots (one-to-many, exchangeable) | done: `aggregate` per parent of a parameterised factor; noisy-OR by an OR chain, logistic by count chains, auxiliary variables internal, bounded per table, per instance (an estimate of what solving it holds, 1.24 to 2.1x measured need) and per factor, all before allocation, naming the factor; one variable twice in a slot refused; equal to the dense CPT over n explicit parents, n = 0 .. 8, to 1e-12 on 60 random models (`sql/param.sql`) and in the engine (`test/engine`); refused for sampling (zeros); restricted calls equal unrestricted |
| 2 | composite models (members plus own factors, one network) | done: `gaps.add_member`, `gaps.model_member` (RESTRICT on the member, cycles and hidden members refused, config_dump), `member.stripe` names; grounding, `validate` and the row estimate over the union; bit-identical to the flat model on pg.ddx.io's three-network example with a noisy-OR and a logistic combiner; restricted == unrestricted through the aggregating mappings; SQL composition of the members' marginals differs for a labelled person (0.783 vs 0.824) (`sql/composite.sql`); dump and restore (`test/dump`).  `learn_cpts` refuses a composite |
| 2 | `marginals` / `impute` restricted to some entities | done: optional `rel, entities` arguments ground only the requested entities' components (closure over the ground graph, set-at-a-time rounds, bounded at 1e7 entities and 1e4 rounds; a long closure gives up for the whole grounding); bit-identical to the unrestricted rows on fixed and 150 random models, NULL keys under NOT NULL that does not hold, and mixed-case keys (`sql/subset.sql`); 230 of 318,000 emails in 110 ms against 33 s (local, loaded host; `bench/RESULTS_SUBSET_2026-11-21.md`, which also measures unindexed nullable keys and chains).  Checks validity only for the components it grounds.  No d-separation pruning; `select_rows` (Phase 4) stays separate |
| 2 | models over views and foreign tables (pg.ddx.io Gap 4) | done: grounding uses no system column (a marker column replaces `p.ctid`), `declare_attribute` accepts relkinds r, p, m, v, f and refuses the rest; a non-unique key over a view is an error saying so; m1's view gives the hand posterior and every relkind the same rows (`sql/views.sql`).  A view over volatile functions must be stable within a grounding (DESIGN.md "Snapshots") |
| 2 | bin edges as part of the model (pg.ddx.io Gap 6) | done: `declare_attribute(..., edges => float8[])` on a numeric column, n edges and n + 1 caller-given labels, `width_bucket` + 1 bins, NaN missing; compared in the column's own float type or numeric; learned counts equal `width_bucket` by hand, the latent-class posterior equals the closed form per bin, edges kept by dump and restore (`sql/bins.sql`, `test/dump`) |
| 2 | `SupportRequestRows` for the SRFs | done: catalog plus `stanullfrac` estimate, under the `pg_stats` visibility rule; ROWS fallback; no lock waits, none on a standby or under SERIALIZABLE; replans on ANALYZE (`sql/rows.sql`) |
| 2 | grounding capacity (pg.ddx.io N1) | done: `_ground` returns an expanded composite, so the arrays may pass 1 GB together (5.25M rows x 7 attributes, 1.1 GB, failed after 381 s, now `learn_cpts` completes); 2^26 variables (auxiliary included) or parent links and 134M table cells per call checked before any table is built, parameterised factors' tables sized by `_param_size` without building them, an `ERROR` naming the model (`sql/infer.sql`, `sql/param.sql`, `bench/capacity.sql`).  With parameterised factors the check needs the grounded instances, so it fires after grounding them (167 s at 1M rows x 4 noisy-OR; 980k rows, 1.07 GB of cells, completes), not in seconds.  Past 2^26: hand the engine the temp tables (Phase 6) |
| 2 | grounding cost | **open**: entity keys are typed composites and temp tables are reused per transaction: `marginals` 2.0-2.6x faster on the hotel workload (10.3 s for 2M variables on EC2), 1.7x on a 900-attribute model, 3 ms slower on a 2-attribute one (`bench/RESULTS_GROUNDING_2026-11-20.md`); keys of the same types share tables whatever their names, so 300 and 2,000 relations keyed by differently named int columns hold main's lock count plus 12 and take 0.70-0.83x its time per call (local), and more than 100 key shapes is an `ERROR`; what remains is sorting integer instance rows (Phase 6) |
| 3 | Gibbs sampling for components too large for exact | done: `gaps.samples` (per chain), `gaps.seed`; 4 chains from dispersed starts, refused (`ERROR`) when two chains' estimates differ by more than 0.1.  On models of at most 12 variables (20,000 random strictly positive cases) and the 6 x 6 grid, Rao-Blackwellized marginals are within 0.1 of exact at 4,000 samples (largest error 0.025) with no refusals; the review's multimodal grid and hub models are refused.  The check cannot see chains all stuck in one mode, so a sampled answer can still be wrong without an error (DESIGN.md "Gibbs sampling, as built").  Refusal on zeros, cancellable (`test/engine`, `sql/infer.sql`) |
| 8 | PGXN packaging | done: `META.json` (`pgxn_meta` clean), `make dist`, `make check-meta` in the flake and CI, `.github/workflows/release.yml`; the zip builds and passes on PGDG 17, 18, 19 with gcc `-Werror`.  0.1.0 published 2026-11-22 by the release workflow (PGXN HTTP 303); the PGXN, GitHub and Codeberg zips are identical, and the PGXN download passes 13/13 |
| 8 | 0.2.0 with an update path (pg.ddx.io round two N3) | done, not released: `pg_gaps--0.1.0--0.2.0.sql` brings both 0.1.0 catalogs (release v0.1.0 and pre-release d35680c) to the 0.2.0 install script's objects; `test/upgrade` builds each one's library from its commit, updates, and requires identical marginals bit for bit, identical catalog rows, a kept `REVOKE`, no function left on an old library, and objects equal to a fresh install (fails when one `CREATE OR REPLACE`, policy or constraint change is left out).  The C entry points refuse a library/SQL version mismatch with an `ERROR` and hint; the support function gives no estimate instead (cached per backend; on PG 17.0-17.7, which lack the `pg_extension` syscache, read on every call).  A view over a dropped function stops the update whole (tested; documented: drop and recreate it).  In the flake (PG 17, 18, 19), CI and `dev/qualify-pgdg.sh`; the in-place update (one library name, replaced, then `ALTER EXTENSION pg_gaps UPDATE`, `test/upgrade/inplace.sh`) in CI, `dev/qualify-pgdg.sh` and `dev/regress.sh` only |
| 3 | full hotel workload with its vertical factors | done: runs exact, components of at most 4 variables (`bench/hotel.sql`, `bench/RESULTS_HOTEL_2026-11-20.md`) |

Follow-ups from pg.ddx.io round two (2026-11-22), not in 0.2.0:
EM rebuilds CPT factors' tables with `array_agg`, which stops at 2^26
elements, so a model whose CPT factors hold between 2^26 and 134M cells
passes the up-front bound and fails in EM's first step with an unnamed
error (capacity re-review N1); past 2^26 variables per call means
handing the engine the grounding temp tables directly (Phase 6).

## Phase 1: model catalog and validation

**Goal:** a user can declare a first-order Bayesian network over an
existing table, and the extension refuses any model that does not define a
valid distribution.

Delivers:
- Catalog tables in schema `gaps` (DESIGN.md "Model catalog"), each
  registered with `pg_extension_config_dump`, and each serial sequence
  registered too, so pg_dump keeps user models.  User objects are named by
  `regclass` plus their name, columns by name, never by attribute number
  or type OID, and every use re-checks the names.
- `create_model`, `drop_model`, `declare_attribute`, `add_stripe`,
  `add_stripe_qual`, `add_factor`, `map_factor`, `validate`.  Every
  function runs as its caller (DESIGN.md "Security"); triggers validate
  every catalog row, and row-level security limits each role to the models
  its role owns, so direct DML on `gaps.*` meets the same checks.
- Validation at the trust boundary: domain non-empty and duplicate-free;
  CPT length equals the product of the domain sizes; every conditional
  distribution non-negative and summing to 1 within 1e-9; mapping columns
  exist and are deterministic, and the equalities plus the parent side's
  constants determine the parent's key `Kp`; entity-set terms type-check
  against the relation, touch only deterministic columns, and use only
  immutable operators.
- Data-dependent validity (DESIGN.md "Validity"): within each factor the
  child stripe shares no RV with a parent; every mapping is total on the
  child entities; every value of a declared attribute, present or
  missing, is covered by exactly one child stripe; no directed cycle.
  Checked at every grounding.  Before grounding, `validate` runs the
  dependency-graph check [W11 3.3.2] from the catalog alone; it proves
  acyclicity or names the cycle it found, and does not trace lineage, so
  a cycle there is not a rejection.
- Privilege checks on every referenced column, as the caller.

Done when: regression tests cover each rejection with a `-- fail` case and
each acceptance with a model that grounds; the model of [W11 fig. 3.5]
(T2465-2478) is accepted, and a hand-built model whose grounding has a
directed cycle is rejected (the thesis gives no verdict for fig. 3.5 and
fig. 3.4 is an image, so the cyclic case is ours, checked by grounding
it); the catalog survives `pg_dump` / restore into a fresh database (TAP
test); a model over a table that was dropped or had a column dropped
fails with an error naming it.

## Phase 2: exact inference for independent rows, and CPT learning

**Goal:** the first useful feature.  For models whose grounded
components are single rows (only horizontal factors, maximal entity sets,
no one-to-many mappings), return the posterior of every missing value
given the evidence in its own row.

Delivers:
- The standalone C inference core (no PostgreSQL headers): discrete
  factors, product, marginalise, reduce by evidence, variable elimination.
- Grounding, and a check that refuses (for now) any model whose
  components are larger than one row; Phase 3 lifts that.
- First-order sharing: cache posteriors keyed by the canonical form of
  the grounded component for the duration of the query [W11 4.5.6].
- `gaps.marginals(model, rel)` -> `(key, attribute, value, probability)`;
  `gaps.impute(model, rel)` -> MAP completion per row.
- `gaps.learn_cpts(model [, alpha])`: maximum-likelihood CPTs from rows
  complete for each factor's variables, with additive (Laplace) smoothing;
  the data is read as the caller and the CPTs written by a definer writer.
  The BayesStore system implemented inference only; its thesis lists
  in-database learning as future work [W11 ch. 8], and a workshop paper
  discussed learning for hierarchical FOBNs (T2496-2499).  Without it the
  extension is unusable on real data.
- EM for factors whose variables are missing in some rows: the engine's
  E-step (`gx_expected_counts`, exposed as `gaps._expected_counts`)
  computes each grounded CPT's family posterior (child and parents
  jointly, since a family can have several missing variables) from the
  same bucket tree as `marginals`, summed per first-order factor; the
  loop is `learn_cpts(model, alpha, method => 'em')` (DESIGN.md
  "Learning with missing values").  Exact only: a component too large
  for exact inference is an `ERROR`, since a Gibbs E-step would make the
  M-step's monotonicity a matter of luck.
- `SupportRequestRows` support functions for the SRFs.

Done when: a brute-force possible-worlds oracle agrees with every
marginal to 1e-12 on generated small models; the pgmpy check (Q5) agrees
on the same models to 1e-9; probabilities in every output group sum to 1
within 1e-12; a row with no missing values produces no output rows;
first-order sharing is measured on a horizontal-only sensor workload (the
hotel workload of [W11 4.5.1] minus its two vertical factors, which need
Phase 3) and the speedup is reported with an A/A run beside it, not
projected.

## Phase 3: vertical correlations

**Goal:** correct posteriors when rows are correlated with each other
(sensor 2's reading depends on sensor 1's at the same time).

Delivers:
- Tuple correlation graph and its connected components; each component is
  grounded and solved on its own.
- Exact inference (variable elimination with a min-fill order) when the
  component's induced width is under a bound; above it, Gibbs sampling
  with `gaps.seed` and `gaps.samples`, deterministic given both, only for
  components whose CPTs are all strictly positive (DESIGN.md "Inference":
  Gibbs cannot cross zero-probability regions).  A large component with
  zeros is an `ERROR` naming the reason.  Four chains run; when they disagree by more than 0.1 on any
  probability, the answer is an `ERROR`, not a guess.
- `gaps.max_component_vars`: declined.  `gaps.max_factor_cells` and
  `gaps.max_total_cells` already refuse an exponential factor before it
  is built, and they measure what costs memory, which a variable count
  does not.  Sampling holds memory linear in the component (charged to
  `gaps.max_total_cells`) and takes time proportional to 4.4 x
  `gaps.samples` times the component's factor scopes, which the caller chooses and can
  cancel.
- Output columns say which method answered and, for sampling, how many
  samples it used: `method` ('exact', 'gibbs', or for `impute`
  'gibbs-marginal-argmax') and `samples` (NULL for exact).

Open: start two of the four chains from forward samples of the prior
(evidence respected), which in a prototype caught the ternary-hub case on
4 of 5 seeds and cut the alternating hub from 6 to 4 of 40 accepted
wrong answers (DESIGN.md "Gibbs sampling, as built").  It narrows, it
does not close, the same-mode gap.

Done when: exact and oracle agree on correlated models, including
coarse entity sets and one-to-many mappings; Gibbs is within a stated
tolerance of exact on every model both can solve, at the documented
sample count; the full hotel workload of [W11 4.5.1] runs; a model that
exceeds the bound errors instead of hanging; the query is cancellable
during sampling (`CHECK_FOR_INTERRUPTS`).

## Phase 4: probabilistic selection

**Goal:** `SELECT ...  WHERE` over missing values, with each result row's
probability of existing [W11 4.2].

Note (2026-12-01 review): the catalog cannot yet represent a derived
`Exist` attribute.  `gaps.attribute` requires `rel`, `attname` and
`typname` NOT NULL, and `_attribute_check` and `_resolve` reject a
column-less attribute, but selection and join both add an `Exist` stripe
and deterministic factors to a derived model.  As it stands Phase 4
forces a catalog migration mid-phase.  Settle the shape first (make `rel`
and `attname` nullable plus an `attribute.kind` of `'column'` or
`'exist'`, or a derived-model object tied to the deferred Q8 handle),
write it into DESIGN.md, and ship it in 0.3.0's update edge so the
migration is planned, not discovered.

Delivers:
- Selection over the model: `Exist` stripe and factors.  `Exist` is
  deterministic and is computed from each world, never sampled.
- Selection over the data: PlainSel (closure over the correlation graph),
  FactorSel (zero-probability filtering, only for rows with no vertical
  correlations), EvidenceSel (Bayes Ball early stopping), and FullSel
  (both).
- `gaps.select_rows(model, rel, predicate)` -> rows plus `P(exist)`;
  predicates are conjunctions of `attribute op constant`, stored and
  checked as in Phase 1.  A user-declared `Exist` attribute on a base
  table is honoured.

Done when: for every row that PlainSel and a variant both return, the
probabilities agree with each other and with the oracle to 1e-12; every
row a variant drops has `P(exist) = 0` under the oracle or is independent
of every returned row given the evidence; and on the synthetic hotel
workload, output size and run time are measured against table size,
missing ratio and connectivity, the four variants ordered as in
[W11 fig. 4.8-4.11], each with an A/A noise floor.

## Phase 4b: predicate language

Disjunction and negation in selection predicates [BW08 3.1] (the paper
mentions both and gives no algorithm), and joint-distribution output for
a selection (the paper's `INFER joint-distr`, [BW08 4.5]) bounded by
`gaps.max_component_vars`.  Done when both agree with the oracle.

## Phase 5: projection and join

Delivers projection that keeps correlated attributes (closure to a
fixpoint) and drops dead factors, with the primary key required in the
projection list [W11 4.3], and joins on probabilistic attributes as
selection over the cross product with an `Exist` factor [W11 4.4], with
the join's evidence closure.  Top-k completions for k > 1 over FOBN
models land here, with the join they are most useful for.  Done when both agree with the oracle on small models and
with a manual SQL formulation of the same possible-worlds computation.

## Phase 6: planner integration and grounding cost

Grounding dominates: about 100 times the inference cost at 2M variables
(`bench/RESULTS_SHARING_2026-11-19.md`).  Entity keys are now typed
composites joined once per step, with jsonb built only for reported
variables, and the entity tables are created once per transaction per
key shape and truncated after: on EC2, `marginals` is 2.0-2.6x faster at
200,000 and 2M variables and 1.7x on a 900-attribute model, A/A checked,
and 3 ms (25-30%) slower on a 2-attribute model, from creating the
tables in each transaction (`bench/RESULTS_GROUNDING_2026-11-20.md`).
Tables are shared by key shape (types, typmods and collations, not
column names), so a model over many relations with same-typed keys
holds one set; a model with more than 100 shapes is refused, since each
holds about 16 locks until commit (doc/DESIGN.md, "Key shapes").
No step is dominated by keys any more; a third of what is left is the
coverage check and array assembly, sorts over integer instance rows.
Next: fold the coverage check into building the instances, and measure
assembling the engine's arrays in C over SPI.

Grounding reads the user's tables in many statements, so under READ
COMMITTED a concurrent commit can make its steps disagree.  It detects
the case it can see (a mapped parent row with no entity) and recommends
REPEATABLE READ (doc/DESIGN.md, "Snapshots"); **open**: grounding under
one snapshot at any isolation level, which needs the reads in C over SPI
with one registered snapshot, and fits with moving the assembly there.
Moving assembly to C also lifts the one-call ceiling (2^26 variables or
parent links, 1 GB per array, 134M cells; the cause of the EM
late-failure noted under Phase 2's status) by streaming instead of
building PL/pgSQL arrays.  Keep the grounder glue-side (a
`gaps_ground.c` producing a `gx_bn`): the engine in `src/engine` stays
free of PostgreSQL headers, so the standalone and sanitizer tests keep
working (2026-12-01 review).  Then costs for every SRF from model
statistics (component sizes, distinct evidence signatures), so plans are
reasonable without hints.  A custom scan only if a measurement shows the
SRF form costs something real; otherwise this phase closes with that
measurement.

## Phase 7: CRF instance for information extraction

**Goal:** BayesStore's second instance [W11 3.4, 5, 6, 7].

Delivers: token table and factor-table (`MR`) conventions; entity tables
as a pivot of the most-likely labels [W11 6.2]; Viterbi top-1 and
incremental top-k; forward-backward marginals; constrained Viterbi and
SelViterbi for selections; the join-key hash filter for joins over the
most-likely world and rank-join for probabilistic joins; the projection
hybrid [W11 6]; Gibbs and query-driven MCMC-MH for skip-chain models and
aggregate constraints, and the per-document hybrid plans and
algorithm-choice rules of [W11 7.3-7.6].  Model weights are loaded, not
trained (CRF training is out of scope, as it was for BayesStore).

Done when: Viterbi equals brute force on short sequences; forward-backward
marginals sum to 1 and equal brute force; top-k comes out in
non-increasing probability with no duplicates; the query-driven variants
return the same answers as the naive plan.

## Phase 9: learning that follows drift (pg.ddx.io note 3)

**Goal:** refit a model often from small batches of new labels against a
drifting population, while yesterday's model keeps serving, without
leaving the database.  The asks are pg.ddx.io's
(`pg_gaps-note-3-from-pg.ddx.io-2026-11-22.md`), in their order of use.
Already in 0.2.0: frozen factors (A4's "fit only the new factor", N4),
`drop_factor` and `add_factor` on an existing model (A4), lineage
columns `gaps.model.parent` and `note` (A10).

Delivers, in this order, each with its oracle:
- **Sufficient statistics (A1).**  `gaps.factor.counts float8[]` in the
  CPT's layout, written by `learn_cpts`, and a batch form that adds the
  counts of some entities (the restricted grounding of `marginals`) to
  the stored ones, so a nightly batch costs in proportion to the batch.
  For the 'counts' method this is exact: counts are additive.  For EM the
  stored expected counts are those of the CPTs that produced them, so an
  added batch is one step of incremental EM, not the batch fixed point;
  the output must say which.  Oracle: batch-by-batch counts equal one
  full count over the union, bit for bit.
- **Weights and forgetting (A2).**  A row weight (a column named in
  `declare_attribute` or per model) that multiplies a row's contribution
  to the counts, and a decay applied to stored counts before a batch is
  added (`half_life` per factor or model, in the unit of a declared time
  column).  Oracle: weighted counts against SQL `sum(weight)` grouped by
  cell; decay against the closed form.
- **Last round's posterior as this round's prior (A3).**
  `gaps.prior_from(model_new, model_old, scale)` sets each factor's
  prior to `scale` x the old model's stored counts plus its prior, for
  factors that match by name and shape; refuses a shape mismatch, naming
  the factor.  Together with frozen factors this is the Bayesian update
  between rounds.
- **Per-entity answers for review and labelling (A6, A7).**
  `gaps.explain(model, rel, entities, attname)`: for each requested
  entity, the change in the target's posterior log-odds when each
  factor's observed child is removed from the evidence (exact for any
  network, one restricted inference per factor per entity, so bounded by
  the number of factors); for naive-Bayes-shaped models it equals the
  familiar per-feature log-likelihood ratio.  Entropy and margin per
  entity as columns of a `gaps.uncertainty(...)` call, or a documented
  query over `marginals`; expected information gain about a factor is
  later.
- **Diagnostics per factor and slice (A5).**
  `gaps.factor_report(model, rel, entities, group_by)`: per factor and
  per group of rows, the mutual information between the child and its
  parents under the current CPTs given the evidence, the average log
  likelihood of the observed child, and the divergence of the observed
  child's distribution from what the CPTs predict for those rows (KL, and
  a chi-square p-value).  An evaded feature shows as information falling
  toward zero, or labelled and unlabelled slices parting.
- **Soft evidence (A8).**  Virtual evidence: an observed attribute may
  carry a likelihood vector per row (a column of `P(value)`), entered in
  inference as a likelihood factor on the variable and in learning as
  fractional counts.  Needs an engine change (evidence as a factor, not a
  clamp).  Oracle: brute force over worlds with the likelihood weights,
  and pgmpy's virtual evidence.
- **Fitting logistic and noisy-OR weights (A9).**  Maximum a posteriori
  weights with a Gaussian prior (L2, or centred on last round's weights),
  inside EM's M-step for models with latent variables; aggregate-slot
  noisy-OR with person-level labels first, since that is the case named.
  Oracle: scikit-learn's logistic regression on complete data; a
  brute-force likelihood maximiser on small noisy-OR models.

Nothing here logs, dumps or exports model contents outside the catalog:
feature definitions and fitted CPTs are an evasion guide, and any export
added later is opt-in (pg.ddx.io's request).

## Phase 8: release engineering

Before 1.0: `make dist` from `git archive` with `.gitattributes`
export-ignore, `META.json` for PGXN, a tag-triggered release workflow,
SGML docs, `SECURITY.md`, the distro packaging the workspace release
checklist requires, sanitizer and fuzz jobs for the C core, and a
coverage gate.  Decide `trusted` after a security review (default stays
untrusted).

From the 2026-12-01 review, cheap steps that need not wait for SGML:
- A flat `doc/REFERENCE.md`: every public function (signature, args,
  returns) and a settings table for the five GUCs with default and
  range.  `gaps.share_components` and `gaps.seed` are documented nowhere
  a user looks; the README discusses sampling without naming
  `gaps.seed`.  The ~25 functions live only in the design doc and by
  example.
- A `SECURITY.md` saying where to report a vulnerability.
- A `packaging/README.md` recording the decision that distro recipes
  (.rpm/.deb/.apk) stay out of the repo: a PGXS extension builds
  per-distro-per-major, which is PGDG's and PGXN's job, not repo recipes
  that go stale each PG minor.  PGXN plus a PGDG request if adoption
  warrants is the channel.
- CI coverage gaps the review found: no non-C locale leg (the class of
  the `bins` bug, caught only at release), pgmpy runs on one major
  (array unpacking differs per major), and no bounded scale smoke test
  for composites and aggregating slots (only hand-worked examples and
  by-hand bench runs cover them).  A binary `pg_upgrade` leg belongs in
  the PGDG matrix, not the single-major flake.

---

## Smaller items (2026-12-01 whole-project review)

Verified findings not tied to one phase, cheapest first.  None is a
reachable wrong answer today; each is a latent risk or a scaling cost.

- **Sharing cache is a fixed 1024-bucket table** (`src/engine/gx.c`,
  ~2159).  When components are distinct (the realistic low-sharing case
  that grounding over millions of rows produces), chains grow to
  D / 1024 and each miss walks the chain with a full-key `memcmp`, so
  lookup is O(D^2 / 1024): a scaling cliff exactly where sharing turns
  off.  Size the table from `out->ncomp` (known after grouping) or grow
  on load factor; `e->hash` is already stored, so rehash is mechanical.
  Perf only.  Measure the crossover first.
- **EM's E-step runs a per-variable marginal down-pass it discards**
  (`solve`, ~1551; `gx_expected_counts` reads only `e->fam`/`e->logz`).
  Guard it with `so->fam != NULL` to skip the marginal loop; roughly
  halves the E-step on hub components.  Measure first.
- **Restricted-call closure is O(factors^2)** (`_ground_closure`,
  `_closure_edge`).  Each round re-probes every factor edge of the whole
  model with two inserts, even edges whose frontier did not grow (a
  40-factor chain restricted to 2 variables ran ~3000 EXECUTEs, 1.4 s).
  Drive the loop from the last round's new entities so cost tracks the
  component reached, not the model size.
- **Parent-combination counts use `exp(sum(ln(card)))::bigint`**
  (`_cpt_check`, `learn_cpts`), which is not exact for large products
  and feeds the CPT-length check.  Bounded today by the cell limits, so
  no reachable wrong answer, but a wrong-answer path waiting on a limit
  change.  Replace with an exact saturating-`bigint` product helper.
- **Gibbs cache key is the raw double bit pattern of reduced factors**
  (`build_key`, ~2197).  Only bit-identical factors share; never wrong,
  but any future factor source that computes equal probabilities a
  different way misses.  Document the bit-equality requirement at
  `build_key`; quantize only if a measured workload shows misses.
- **Error messages echo the declared domain** (`pg_gaps--0.2.0.sql`,
  ~1727, ~1738).  The caller owns the model, so it is not a third-party
  leak, but the strings reach the server log, where a reader may lack
  model access.  Decide whether the no-model-contents rule covers domain
  values in errors; if so, gate them behind DETAIL or drop them.
- **Phase 9 diagnostics (`explain`, `factor_report`) must get the same
  no-contents check the errors get**, since mutual information, KL and
  log-odds are functions of the CPTs.  Note it where Phase 9 is built.

## Declined

Nothing yet.  A declined idea goes here with the measurement or argument
that declined it.

## Closed

Phase 0 (2026-11-18).
