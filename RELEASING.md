# Releasing Rika

[[go to README](README.md)]

This is the checklist for releasing a new version of the gem. Scripts do the
mechanical edits, the checks, and the build. Tagging, pushing, and `gem push`
are deliberately manual.

Run the release commands from a git checkout (so the gemspec can list tracked
files) under JRuby with `TIKA_FILESPEC` (or legacy `TIKA_JAR_FILESPEC`) pointing
to an Apache Tika distribution (so the test suite and smoke test can load Tika).

## 1. Review

- [ ] `RELEASE_NOTES.md` lists every user-visible change under the
  `### vX.Y.Z (Unreleased)` (or `### Unreleased`) heading, with migration notes
  for breaking ones.
- [ ] `README.md` and `EXAMPLES.md` are current, including the CLI help text in
  `README.md`.
- [ ] The target version follows [Semantic Versioning](https://semver.org/).
- [ ] Optionally, have an AI agent follow
  [dev/prompts/release-review-prompt.md](dev/prompts/release-review-prompt.md)
  to report what is left to do.

## 2. Set the version

```bash
VERSION=2.3.0   # the new version; later commands use it
bundle exec rake "release:bump[$VERSION]"
git --no-pager diff
```

`release:bump` sets the version in `lib/rika/version.rb`, and changes the
release notes' unreleased heading (`### vX.Y.Z (Unreleased)` or
`### Unreleased`) to `### vX.Y.Z (YYYY-MM-DD)`. It changes nothing if the
version is malformed, older than the current one, already released, already has
an invalid-dated heading in `RELEASE_NOTES.md`, or does not match a versioned
unreleased heading.

For a prerelease, such as `2.3.0.pre.1`, it leaves the unreleased heading in
place and adds the prerelease's heading below it. Before the final release,
move the prereleases' notes up under the unreleased heading.

## 3. Commit and push

```bash
PACKAGING=1 bundle exec rake test
git add -u
git commit -m "Release version $VERSION"
git push origin main
```

`PACKAGING=1` includes the specs that build and install the gem.

## 4. Check and build

```bash
bin/pre-release-check
```

`bundle exec rake release:check` does the same. It stops at the first problem.
It checks that:

- there are no uncommitted changes, and `main` is checked out and in sync with
  `origin/main`
- the release notes have a finalized, nonempty section with a valid
  `(YYYY-MM-DD)` date for the version, and no invalid-dated heading for it (it
  warns if there are also unreleased notes)
- the tag does not exist yet (locally or on `origin`)
- RuboCop and the full RSpec suite (with `PACKAGING=1`) pass

It then confirms that nothing changed while the checks ran, builds
`pkg/release/rika-X.Y.Z-java.gem`, confirms nothing changed during the build, and
prints the commit, the gem's SHA256, and the commands for the steps below.

That file is the release artifact: do not rebuild it. (`rake build` writes to
`pkg/`, so it does not replace it.)

## 5. Smoke-test the gem

```bash
bundle exec rake release:smoke_test
```

This installs the gem in a temporary directory, where it can load only its
declared dependencies (and JRuby's default gems), and verifies that the
documentation is packaged and that `rika --version`, `rika --help`, CLI file
parsing, and `Rika.parse` all work.
It catches files and dependencies missing from the gemspec. To test another gem
file, use `bundle exec rake "release:smoke_test[path/to/file.gem]"`.

## 6. Tag and publish

Copy these from the output of `bin/pre-release-check`, which fills in the
commit:

```bash
git tag -a "v$VERSION" -m "Version $VERSION" <commit>
git push origin "v$VERSION"
shasum -a 256 "pkg/release/rika-$VERSION-java.gem"   # compare with step 4's
gem push "pkg/release/rika-$VERSION-java.gem"
```

- [ ] Push `main` and the tag to any mirrors (such as GitLab and Bitbucket).
- [ ] Check that the version is listed at
  <https://rubygems.org/gems/rika>.
- [ ] Optionally, create a
  [GitHub release](https://github.com/keithrbennett/rika/releases/new)
  from the tag, with the version's section of the release notes. GitHub shows
  line breaks in release descriptions, so join each item's wrapped lines first.

## 7. Start the next version

Right after publishing a final (non-prerelease) version, bump `VERSION` to the
next patch prerelease (for example, `2.3.0` → `2.3.1.pre`) and add an
`(Unreleased)` heading to `RELEASE_NOTES.md`, so local development builds are
distinct from the released gem:

```bash
bundle exec rake release:start_next
git --no-pager diff
git add -u
git commit -m "Start development on 2.3.1.pre"
git push origin main
```

If the next release turns out to be a minor (or major) version instead of a
patch, simply change the `(Unreleased)` heading in `RELEASE_NOTES.md` before
running `release:bump`.

## If a Release Is Broken

Yank it with `gem yank rika -v X.Y.Z --platform java`, fix the problem, and
release a new patch version. Do not reuse the version number or move the tag.

---

The release scripts are in `scripts/release/` and are not included in the gem.
