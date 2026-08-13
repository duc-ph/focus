# Publishing focus on Homebrew (personal tap)

focus is distributed through a personal tap — a GitHub repo named
`homebrew-focus` under your account. Friends then install with:

```bash
brew install duc-ph/focus/focus     # taps automatically on first install
```

## One-time setup

1. Create a public GitHub repo called **`homebrew-focus`** (the `homebrew-`
   prefix is required; `brew tap duc-ph/focus` resolves to it).
2. Copy `focus.rb` from this directory into it as **`Formula/focus.rb`**.

## Releasing a version

1. Commit everything and tag the release in the `focus` repo:

   ```bash
   git tag v1.1.0 && git push origin main v1.1.0
   ```

2. Compute the tarball checksum GitHub serves for that tag:

   ```bash
   curl -sL https://github.com/duc-ph/focus/archive/refs/tags/v1.1.0.tar.gz | shasum -a 256
   ```

3. In `homebrew-focus/Formula/focus.rb`, set `url` to the new tag and
   `sha256` to that checksum, then commit and push the tap.

4. Verify on a clean machine (or after `brew untap duc-ph/focus`):

   ```bash
   brew install duc-ph/focus/focus
   brew test focus
   ```

## Why this is the secure way to do it

- **Checksum pinning**: Homebrew refuses to install if the downloaded tarball
  doesn't match `sha256`, so a tampered download (or a silently moved tag)
  fails loudly. Never point `url` at a branch — only at tags.
- **No third parties**: the formula builds a virtualenv from the tarball with
  zero PyPI resources (focus is stdlib-only), so the tag tarball is the entire
  supply chain.
- **Root is opt-in and visible**: `brew install` itself never runs sudo; the
  caveats tell users exactly which command installs the root daemon
  (`sudo focus install`) so nothing privileged happens implicitly.

## Clean uninstall story for users

```bash
sudo focus uninstall --purge   # daemon gone, sites unblocked, config/state/logs/apps deleted
brew uninstall focus           # removes the CLI
brew untap duc-ph/focus        # optional
```
