# Releasing

1. Merge into `main` and **push `main`**: `git push`
2. Tag and push: `git tag v2.1 && git push origin v2.1`

GitHub Actions then tests and builds the app, attaches `Jot-<version>.dmg` and `Jot.dmg` to a release, and updates `Casks/jot.rb` on `main`. Run `git pull` afterwards.

Use a new tag for each release. Don't delete and re-push one.
