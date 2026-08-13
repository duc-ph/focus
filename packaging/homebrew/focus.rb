# Homebrew formula for focus. Lives in the tap repo
# github.com/duc-ph/homebrew-focus as Formula/focus.rb — this copy is the
# template; update `url` and `sha256` for each release (see README.md).
class Focus < Formula
  include Language::Python::Virtualenv

  desc "Scheduled, friction-based social media blocker for macOS"
  homepage "https://github.com/duc-ph/focus"
  url "https://github.com/duc-ph/focus/archive/refs/tags/v1.1.0.tar.gz"
  sha256 "REPLACE_WITH_TARBALL_SHA256"
  license "MIT"

  depends_on :macos
  depends_on "python@3.12"

  def install
    # Pure-stdlib package: the virtualenv contains only focus itself, so the
    # install is fully pinned by the tarball sha256 above.
    virtualenv_install_with_resources
  end

  def caveats
    <<~EOS
      focus blocks sites by editing /etc/hosts via a root launchd daemon,
      driven by the Focus menu-bar app. To finish setup:
        sudo focus install     # install the schedule daemon
      then build and launch the Focus menu-bar app (packaging/menubar/build.sh),
      which is how you turn blocking on/off and edit settings.

      To uninstall cleanly, run this BEFORE `brew uninstall focus`:
        sudo focus uninstall --purge
      (removes the daemon, unblocks all sites, and deletes config/state/logs)
    EOS
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/focus version")
  end
end
