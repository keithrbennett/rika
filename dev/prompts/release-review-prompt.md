# Release Review

Report what still needs to be done to release Rika, based on the actual state
of the repository. This works before or after `rake release:bump`. It is
advisory, and covers what needs judgment; `bin/pre-release-check` does the
mechanical checks.

Do not edit files, change git state, build the gem, or run `release:bump`,
`release:start_next`, `release:check`, or `bin/pre-release-check`.

## Steps

1. Read [RELEASING.md](../../RELEASING.md), the canonical checklist.
2. Determine the state: the latest commit, `git status`, the version in
   `lib/rika/version.rb`, the top headings in `RELEASE_NOTES.md`, and the
   previous release's tag (`git tag --sort=-v:refname`). The version has been
   bumped if `RELEASE_NOTES.md` has a dated `### v<version> (YYYY-MM-DD)`
   heading for `VERSION` (which may appear below an unreleased heading for a
   prerelease) and that version is not yet tagged.
3. Compare the changes since the previous tag (`git --no-pager log --oneline
   <tag>..HEAD`, and the diffs of `lib/`, `exe/`, and `rika.gemspec`) with the
   release notes. List:
   - user-visible changes missing from the notes: CLI options, environment
     variables (`TIKA_FILESPEC`, `TIKA_JAR_FILESPEC`, `RIKA_CACHE_DIR`,
     `RIKA_OPTIONS`), Tika version compatibility, output formats, error
     behavior, the Ruby API, and dependencies
   - notes that do not match any actual change
   - breaking changes not described as such, or without migration notes
4. Check that the version number suits those changes under Semantic Versioning.
5. Check `README.md` and `EXAMPLES.md` against the changes: options, examples,
   Tika setup instructions, and the CLI help text (compare with
   `bundle exec exe/rika -h`). Also check `rika.gemspec`'s `summary`,
   `description`, and `post_install_message`.
6. Classify each untracked or modified file: commit, ignore, delete, or expected
   for the release.

## Output

Start with the latest commit, whether the version has been bumped, the previous
release, and the target version. Then give one checklist, with the items that
need attention first:

- `[ ]` needs action: the file, and what to do
- `[?]` needs the maintainer's decision: the question
- `[x]` verified: a few words of evidence

End with the remaining steps of `RELEASING.md`, in order.
