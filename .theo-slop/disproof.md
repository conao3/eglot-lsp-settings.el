# Stage 2 independent disproof

Reviewed `54986f3bd8bcc52c2b720604bbfb75657151e3c2`

**9 survived / 2 disproved / 0 vetoed**

Reviewed all six Stage 1 files and traced the eleven findings against definitions, callers, fixtures and exports. Ran targeted helpers in temporary Debian Emacs 30.1 with Vow and skipped Cort declarations. No full Emacs 31.1 suite or end-to-end run. Single timings illustrate fixed waits only. No measured runtime speedup is claimed.

Preserve all listed public symbols, valid generated data formats, standalone extractor entry points and timeout safeguards. No victim sleeps identified. Only reports changed.

## S01 (survived) Alternatives can disappear undetected

Tests 340-346 and 410 accept a single-server contact. Restricting installed servers to Vim gopls still returned t without calling eglot-alternatives. With both servers present a spy saw distinct vim-lsp-settings/gopls/gopls and mason/gopls/bin/gopls paths. Registration at 1590-1599 always wraps the contact. Remote setup checks the first choice only. Assert both paths and local delegation.

## S02 (survived) An earlier failure satisfies the cleanup check

The directory fixture at 46 leaves the log shared. Runtime lines 596-608 append to it and 1097-1101 preserve the same failure prefix even during rollback. Suppressing just the new failure insertion gave (nil nil nil) at test 701 in isolation and the expected (nil nil t) after failed-then-ok. Bind a unique log buffer and clean it up.

## S03 (survived) Installer tests wait for ordinary child exits

Tests 470, 542 and 583 completed in about 0.52, 1.13 and 0.22 seconds respectively. The serial worker awaits commands at 1084. Two 0.2 s successes, a 1 s exit 1 and a 0.2 s success impose 1.6 s of requested sleeps. No child is a timeout or cancellation target. Gate the first success until queue length is sampled, let the second finish normally, gate failure through setup after backup creation and release callback work after both registrations. Keep bounded waits and cleanup on failure. Deleting all waits alone could race.

## S04 (survived) Fixture delays add 0.2 seconds in series

Both copies precede their delays at tests 525 and 531. The loop at 1322-1335 awaits Vim then Mason before enqueueing. The helper took about 0.24 s. Substituting pending vows resolved on zero-delay timers yielded the same Mason pyright then Vim gopls order with both resolutions complete. Check the empty queue before each controlled resolution and retain the outer timeout.

## S05 (survived) The Go Lua fixture has no reader in the suite

Tests 255-271 name only pyright, lua_ls and rust_analyzer. Lines 944 and 987 use temporary input. The batch reader enumerates upstream lsp files, and runtime Go settings come from generated data. Direct extraction of gopls.lua returned command gopls, four filetypes and semanticTokens true. The fixture is unused but valid. A direct assertion could cover it without dropping data.

## S06 (survived) Private link step ignores its package URL

The sole call at 688 passes dir, purl and bins. Lines 798-828 derive every target and wrapper from dir and bin specs. The only evaluation of purl is ignore. The reference at 189 is documentation. Limit cleanup to the private argument, its documentation and call. Keep package URL parsing for the plan and preserve the one-argument step callback.

## S07 (survived) The Lua skip loop has a dead local

At 155 src only feeds ignore at 175. The parser helpers read eglot-lsp-settings-lua--src directly. Callers at 233 and 241 depend on cursor movement. The original function byte-compiled in memory. Removing the redundant local and ignore leaves the while loop returning nil. Preserve the parser state variable.

## S08 (disproved) Repeated Settings checks agree

With stub registries and an installed-only row, all three cells at 1367, 1384 and 1396 were blank for nil or filetypes alone and yes for either settings key. The inputs come from different lookups. The repeated short predicate has no demonstrated defect or measured benefit from factoring.

## S09 (disproved) The converters have different input conventions

Lua line 248 handles the :empty sentinel while Vim line 245 preserves a zero-key hash table. Each recursively handles its own nested values. Makefile data loads each extractor independently under emacs -Q. Shared traversal would add coupling without a demonstrated bug or qualifying speedup.

## S10 (survived) Double-quoted braces truncate Vim registrations

Passing LspRegisterServer {'name':'x','note':"}",'allowlist':['go']} through extract-file lost the allowlist. Single quoting the same brace preserved ("go"). Both had the same unrelated missing command diagnostic. The scanner at 187-207 skips only single quotes before slicing the block. Cover escaped double quotes as well as both brace directions.

## S11 (survived) Invalid Vim names enter generated data

For LspRegisterServer {'name':get_name()} the key was the diagnostic string beginning non-literal. For LspRegisterServer {} the key was nil. Both reported only cmd failure. Line 279 discards the status and batch lines 315-325 collect every entry. Preserve name diagnostics and exclude invalid entries before sorting while retaining the public extraction result contract.

## Other leads

The update workflow runs make data and git diff before conditional make check. Only checks need Keg, so unchanged runs could skip a clone. Stage 1 clone times do not establish a workflow speedup. No additional qualifying runtime or CI finding.
