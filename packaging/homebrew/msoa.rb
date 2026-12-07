# Homebrew formula for MSoA.
#
# Not in homebrew-core. Two ways in:
#
#   a tap, no release needed — this file goes to Formula/msoa.rb in a repository
#   called homebrew-msoa, and then
#
#       brew install --HEAD ciao22king/msoa/msoa
#
#   installs whatever main is today. The `head` stanza needs no sha256 because it
#   clones the repository instead of unpacking an archive.
#
#   a tagged release, the stable version — fill in the url and the digest:
#
#       git tag -a v0.1.0 -m "MSoA 0.1.0" && git push origin v0.1.0
#       curl -fsSLO https://github.com/ciao22king/MSoA/archive/refs/tags/v0.1.0.tar.gz
#       shasum -a 256 v0.1.0.tar.gz
#
# Both install the same tree, in the same shape setup.sh makes by hand:
# <prefix>/share/msoa next to <prefix>/bin/msoa, which is what bin/msoa expects
# when it works out its own root.
class Msoa < Formula
  desc "Run apps and installers built for a newer macOS on the macOS you have"
  homepage "https://github.com/ciao22king/MSoA"
  url "https://github.com/ciao22king/MSoA/archive/refs/tags/v0.1.0.tar.gz"
  # Replaced with the real digest at release time (see the header).
  sha256 "REPLACE_WITH_THE_TARBALL_SHA256"
  license "Apache-2.0"
  head "https://github.com/ciao22king/MSoA.git", branch: "main"

  depends_on :macos

  def install
    # MSoA finds its own root from bin/msoa, so the whole tree goes in as it is:
    # lib/, data/ and bin/msoa keep their relative positions.
    libexec.install Dir["*"]
    bin.install_symlink libexec/"bin/msoa"
    # setup.sh is not needed here — Homebrew has already done the copying — but
    # the file is installed with the rest so a hand install looks the same.
    chmod 0755, libexec/"setup.sh"
  end

  def caveats
    <<~EOS
      MSoA installs nothing until you ask it to. Try:
        msoa doctor
        msoa compat ~/Downloads/SomeApp.dmg

      `brew install --HEAD ciao22king/msoa/msoa` follows main; drop the --HEAD to
      go back to the tagged version. The standalone installer is setup.sh.
    EOS
  end

  test do
    assert_match "MSoA", shell_output("#{bin}/msoa version")
    assert_match "msoa translate", shell_output("#{bin}/msoa help")
  end
end
