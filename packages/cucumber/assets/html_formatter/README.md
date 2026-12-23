# Cucumber HTML Formatter assets

These files come from [cucumber/html-formatter PR #588][upstream], at the commit
pinned in `packages/cucumber/pubspec.yaml`. The upstream Git package does not
track its generated assets, so `cucumber` ships them and passes their directory
to the upstream writer.

When updating the pin, check out the new commit, run `npm ci` and `npm run build`
in its `javascript/` directory, then copy `dist/main.js`,
`dist/main.js.LICENSE.txt`, `dist/main.css`, `dist/src/index.mustache`,
`dist/src/icon.url`, and the repository's `LICENSE` to this directory.

[upstream]: https://github.com/cucumber/html-formatter/pull/588
