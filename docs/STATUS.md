# Screen Snip Prompt · Current scope

Pair a screen capture with a prompt for a visual task.

This tool can write captures to the clipboard. Use a test image free of personal data and expect the current clipboard contents to change.

## Validation boundaries

Start with the [source instructions](../README.md) and the [example or implementation](../examples/routing-context-v2.synthetic.json). Compare the observed result with the expected behavior before relying on it.

Check the included catalog before preparing the renderer. Use a temporary screenshot with no private content.

Run `python scripts/check-public-source.py` with Python 3.10 or later for an offline link and inventory check. It does not install dependencies, start a service or validate application behavior.

## Test references

- [`test/clipboard-item.test.ts`](../test/clipboard-item.test.ts)
- [`test/context.test.ts`](../test/context.test.ts)
- [`test/geometry.test.ts`](../test/geometry.test.ts)

## Reporting results

Record the commit, operating system, tool versions, exact command and observed output. Distinguish source checks from interactive use, installation and release qualification. Mark checks that require unavailable inputs as unverified.

## Desktop packaging

The lock includes archive-handling tools through the desktop builder and native module build chain. Review those dependencies before creating an installer. Use only trusted inputs in an isolated build directory and verify the artifact contents and provenance before distribution. A renderer or source check does not validate the installer.
