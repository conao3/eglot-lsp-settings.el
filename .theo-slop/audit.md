# Stage 1 audit

Static review only. No unconditional test passes, redundant forwarding wrappers, code-restating comments or confirmed obsolete runtime paths identified. Process-output waits allow early completion. No timeout or signal victim sleeps are included.

See baseline.json for file coverage and test availability. Each finding needs independent verification before any edits.

## S01  Weak assertion

`test/eglot-lsp-settings-tests.el:340`

The alternatives check at line 410 accepts any function. The contact at eglot-lsp-settings.el lines 1590-1599 is a lambda even with one server. Stub eglot-alternatives and verify that both distinct paths reach it.

## S02  Shared log

`test/eglot-lsp-settings-tests.el:701`

The read-only cleanup test searches the entire installer log. Lines 440 and 542 can emit the same gopls exit message earlier. Suppress the current message and run after failed-then-ok to check for a false pass. Use a fresh log per test.

## S03  Fixed waits

`test/eglot-lsp-settings-tests.el:470`

Two successful installers each sleep 0.2 s. The rollback script at 542 sleeps 1 s before exit 1 and the callback script at 583 sleeps 0.2 s before success. All finish normally. Use explicit release signals after observing queue state, setup during replacement and callback registration respectively. Preserve the timeouts.

## S04  Fixed waits

`test/eglot-lsp-settings-tests.el:525`

The two fixture copies finish before the 0.1 s vow delays at 525 and 531. The preparations run sequentially. Use controlled pending vows and verify that no job queues before resolution.

## S05  Unused fixture

`test/fixtures/lspconfig/gopls.lua:1`

The extraction tests select Lua fixtures by explicit file name. Only pyright, lua_ls and rust_analyzer are requested. Check whether gopls should have its own extraction assertion.

## S06  Unused argument

`eglot-lsp-settings.el:798`

The plan closure at 688 captures purl for link-bins. Its only use inside the function is (ignore purl) at 828. Verify the private call signature against all callers.

## S07  Unused binding

`tools/extract-lspconfig.el:155`

The skip-value loop reads through parser helpers. Its local src is used only by (ignore src) at 175. Check with byte compilation.

## S08  Duplicate logic

`eglot-lsp-settings.el:1367`

All three server row variants at 1367, 1384 and 1396 compute the same Settings column from initialization options and workspace configuration. Check that all three render the same values for empty and populated settings.

## S09  Duplicate logic

`tools/extract-lspconfig.el:248`

The Lua and Vim converters share recursive plist, vector, false and null conversion (tools/extract-settings.el:245). Preserve the different empty-object representations and standalone batch loading if sharing code.

## S10  Extraction bug

`tools/extract-settings.el:187`

The brace scanner skips single-quoted strings only. A double-quoted value containing a closing brace ends the registration early. Put a double-quoted "}" in a field before allowlist and verify that the later field survives.

## S11  Extraction bug

`tools/extract-settings.el:279`

Taking cdr of the name result discards its status. A computed name such as get_name() produces an error string as the entry key. A missing name produces nil. Verify both inputs report a name failure and omit the invalid entry.
