# Screen Snip Prompt

**Developer tool** · Source under review

Pair a screen capture with a prompt for a visual task.

[Current scope](docs/STATUS.md) · [Security](SECURITY.md) · [Contributing](CONTRIBUTING.md)

## Try a small example

Start with [`examples/routing-context-v2.synthetic.json`](examples/routing-context-v2.synthetic.json).

Pair a synthetic image with a harmless prompt. Verify the selected destination and check the resulting clipboard formats. Clear the test data afterwards.

## Scope and data

This tool can write captures to the clipboard. Use a test image free of personal data and expect the current clipboard contents to change.

Use fictional inputs in a separate workspace. Keep credentials, personal data, exports and backups outside the checkout.

## Check the source

Use Node 24.18 or a compatible later 24.x release and npm. See [package scripts](package.json) for the full command list. Start in a clean checkout at the repository root.

```sh
node scripts/verify-vendor.mjs
npm ci --ignore-scripts
npm run build
```

Check the included catalog before preparing the renderer. Use a temporary screenshot with no private content.

Use `npm test` for the included checks with synthetic examples. The `validate` command also expects a PowerShell verifier absent from this checkout. Leave native acceptance pending until that verifier is available. Avoid running the capture workflow against a real desktop during source review.

These checks cover selected components. See [validation boundaries](docs/STATUS.md) before using the results to assess a release.

## License

[Source-available evaluation](LICENSE) applies to the original project material. Third-party components retain their own terms.
