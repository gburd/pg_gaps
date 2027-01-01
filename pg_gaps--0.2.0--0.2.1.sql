/* pg_gaps--0.2.0--0.2.1.sql */

-- complain if script is sourced in psql, rather than via ALTER EXTENSION
\echo Use "ALTER EXTENSION pg_gaps UPDATE TO '0.2.1'" to load this file. \quit

-- 0.2.1 changes only the C library (a Gibbs burn-in floor) and the
-- project's tests and docs; no SQL object changed between 0.2.0 and
-- 0.2.1.  This edge exists only to advance the extension's recorded
-- version so it matches the 0.2.1 library, whose first call checks that
-- the two agree.
