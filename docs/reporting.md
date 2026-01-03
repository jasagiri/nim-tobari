# Reporting and CI Formats

## CLI Report Command

Generate reports from `tobari.cover.json`:

```console
bin/tobari report --in=tobari/tobari.cover.json --format=summary
bin/tobari report --in=tobari/tobari.cover.json --format=html --out=coverage.html --sources=src,examples
bin/tobari report --in=tobari/tobari.cover.json --format=lcov --out=coverage.lcov
```

Use `--scope=NAME` to select a single scope. Default is `all` (union of scopes).

## Formats

- **summary**: quick text totals for procedures, statements, and branches.
- **html**: a lightweight static report for artifact upload, with a file filter and line heatmap.
- **lcov**: works with CI dashboards that accept LCOV (e.g., Codecov, GitLab).

## Notes

- Line/branch data requires compiling with `-d:tobariLine` and `-d:tobariBranch`.
- Use `--sources` to help the report locate source files for inline line rendering.
- LCOV is derived from statement/branch points; multiple points on the same line are aggregated.
