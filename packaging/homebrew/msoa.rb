# Homebrew formula for MSoA.
#
# v0.1.2 is the current tag, so the stable stanza below installs it: the url is
# the tag's source archive and the sha256 is that archive's digest. The digest
# is a placeholder until the tag exists: fill it with
#   shasum -a 256 v0.1.2.tar.gz
#
# The live copy of this file is Formula/msoa.rb in the tap
# https://github.com/ciao22king/homebrew-msoa; this one is kept in step with it.
#
#     brew install ciao22king/msoa/msoa        # v0.1.2
#     brew install --HEAD ciao22king/msoa/msoa # whatever main is today
#
# A new release means: update `url` and `sha256` here and in the tap, and take
# the digest with `shasum -a 256` on
# https://github.com/ciao22king/MSoA/archive/refs/tags/<tag>.tar.gz
#
# Both install the tree in the shape setup.sh makes by hand: <prefix>/share/msoa
# next to <prefix>/bin/msoa, which is what bin/msoa expects when it works out its
# own root.
class Msoa < Formula
  desc "Run apps and installers built for a newer macOS on the macOS you have"
  homepage "https://github.com/ciao22king/MSoA"
  url "https://github.com/ciao22king/MSoA/archive/refs/tags/v0.1.2.tar.gz"
  sha256 "FILL_AFTER_TAG_SHA256_OF_V0_1_2_TARBALL"
  license "Apache-2.0"
  head "https://github.com/ciao22king/MSoA.git", branch: "main"

  depends_on :macos

  def install
    # MSoA finds its own root from bin/msoa, so the whole tree goes in as it is:
    # lib/, data/ and bin/msoa keep their relative positions.
    libexec.install Dir["*"]
    bin.install_symlink libexec/"bin/msoa"
    # setup.sh ships with the tree for people who installed by hand; Homebrew has
    # already done the copying, so it is only made executable here.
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
