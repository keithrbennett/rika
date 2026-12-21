## Release Notes

### v2.3.0 (Unreleased)

#### Apache Tika 4.x

* **Distribution loading and caching:** Added support for Tika 4.x's non-self-contained `tika-app` jar by
  accepting a Tika 4.x distribution zip file (extracted once to `$RIKA_CACHE_DIR`, falling back to
  `$XDG_CACHE_HOME/rika` or `~/.cache/rika`), an unzipped distribution directory, or the `tika-app` jar within
  it alongside its `lib/` directory. Tika 2.x/3.x fat jars continue to work.
* **Improved `TikaLoadError` diagnostics:** Added clearer error messages for missing files, missing or multiple
  `tika-app` jars in a directory, a standalone Tika 4.x jar separated from its `lib/` directory, and invalid or
  unsafe zip archives.

#### Language Detection

* **CharSoup detector:** Added support for Tika 4.x's CharSoup language detector when available, falling back to
  Optimaize on Tika 2.x/3.x.
* **ISO 639-1 normalization:** Normalized detected language codes to ISO 639-1 (2-letter) codes where possible,
  falling back to ISO 639-3 (3-letter) codes when no 2-letter code exists.

#### Documentation & Packaging

* **Usage examples:** Added `EXAMPLES.md` (linked from `README.md`).
* **Trimmed gem contents:** Restricted the gem package to git-tracked library, executable, and documentation
  files, excluding specs and development tooling.

#### Upgrade Notes

* **`TIKA_FILESPEC` replaces `TIKA_JAR_FILESPEC`:** The Tika location is now configured with `TIKA_FILESPEC`.
  `TIKA_JAR_FILESPEC` is deprecated but still supported when `TIKA_FILESPEC` is unset or blank; if both are set
  to different values, Rika warns on stderr and uses `TIKA_FILESPEC`.
* **Normalized `Rika.language` return values:** Region subtags are now stripped and deprecated codes (such as
  `iw`→`he` and `in`→`id`) are remapped across all Tika versions; languages with no ISO 639-1 code return an
  ISO 639-3 (3-letter) code.
* **Upstream Tika 4.x `img:` metadata keys:** Tika 4.x prefixes image metadata keys with `img:` (for example,
  `img:Image Height` and `img:Image Width` instead of `Image Height` and `Image Width`). Code supporting both
  Tika 3.x and 4.x should check both keys (e.g., `metadata['img:Image Width'] || metadata['Image Width']`).
* **Git checkout required for packaging:** Building the gem or evaluating `rika.gemspec` now requires a git
  checkout so the gemspec can list tracked files.

### v2.2.0

* Switched to TikaInputStream for better memory management and performance
* Added dry-run mode (-n/--dry-run) to preview command execution
* Improved error handling and reporting (empty files, symlinks, invalid URLs)
* Enhanced URL validation and processing
* Added comprehensive integration tests
* Moved gem executable from bin/ to exe/, made 'exe' the bindir
* Changed executable shebang from ruby to jruby
* Added prominent warning about quoting wildcards
* Added support for UTF-8 encoding in environment options

### v2.1.0

* Add ability to specify quoted wildcard filespecs on command line so Ruby will expand them.

### v2.0.4

* Fix uninitialized constant StringIO error (issue #16).


### v2.0.3

* Fix parsing of empty files so they do not halt parsing of all files.
* Update gem dependencies.

### v2.0.2

* Now prints source name on line with header and footer lines.
* Improve help text.

### v2.0.1

* Fix license specification in gemspec, update copyright name and year.
* Clarify help text.


### v2.0.0

* Add features:
  * command line interface
  * support for JSON, Pretty JSON, YAML, AwesomePrint, to_s, and inspect output formats
  * optional array mode (previously only nonarray streaming mode).
  * more persistent options can be specified in an environment variable, `RIKA_OPTIONS`.
  * metadata keys can optionally be sorted alphabetically (not all languages though).
  * properties added by Rika to the metadata: data-source, language
  * Filespec or URL data source identifier can optionally be output with metadata and text.
* Add support for Tika 2.8.0, breaks compatibility with Tika 1.x.
* Remove tika-app-1.24.1.jar from code base and gem (but it is still in git history).
* Tika jar file is now downloaded by the user and found via environment variable `TIKA_JAR_FILESPEC`.
* New class ParseResult created to simplify result access and Parser class.
* Add `Rika.tika_version`.
* Add `webrick` dependency, needed for current versions of Ruby.
* Remove deprecated methods `Parser#available_metadata` and `Parser#metadata_exists?`.
* Move `Parser#language` to `Rika.language`.
* Remove `Parser#language_is_reasonably_certain?`, no longer supported by Tika.
* Remove obsolete `LanguageIdentifier` import. Otherwise updated language detection.
* Various refactorings and improvements.
* Add SimpleCov test coverage and Rubocop linting tools to project.
* Set up RSpec configuration to enable --only-failures and --next-failure options.



### v1.11.1

* Add Apache-2.0 license to gemspec.


### v1.11.0

* Replace 2015 Tika jar files w/2020 tika-app-1.24.1.jar.
* Handover of maintainer status from @ricn to @keithrbennett.
* Add rika_helper.rb to provide abbreviated method names for interactive use w/pry, etc.
* Extract parser class to its own file.
* Various cleanup and refactoring.
* Improve README.md documentation.
* Tested successfully on Java 14.
* Move Tika jar file from /target/dependency to /java-lib.
