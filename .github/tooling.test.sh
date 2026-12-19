#!/usr/bin/env bash
exec node --test .github/tooling.test.cjs .github/provision.test.cjs .github/auto-checks.test.cjs
