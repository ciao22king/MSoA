# MacPorts port for MSoA

`Portfile` is the whole port: MSoA has no dependencies to build, so it only puts
the tree in `${prefix}/share/msoa` and links `${prefix}/bin/msoa`.

It is not submitted to `macports-ports` yet. To try it on a Mac with MacPorts:

```sh
mkdir -p /tmp/ports/sysutils/msoa
cp Portfile /tmp/ports/sysutils/msoa/
cd /tmp/ports/sysutils/msoa
port lint --nitpick
sudo port -d install
msoa version
```

Then submit it from a fork of [macports-ports](https://github.com/macports/macports-ports)
as `sysutils/msoa/Portfile`, with a commit message like
`msoa: new port, run newer-macOS apps on older systems, 0.1.5`.

A new version means: `github.setup` above, plus the three checksums, taken from
`https://github.com/ciao22king/MSoA/archive/refs/tags/<tag>.tar.gz`:

```sh
openssl dgst -ripemd160 <tarball>
shasum -a 256 <tarball>
stat -f %z <tarball>
```
