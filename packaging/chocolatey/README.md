# Chocolatey package for MSoA

Build and push by hand, from this folder:

```powershell
choco pack msoa.nuspec
choco push msoa.0.1.2.nupkg --source https://push.chocolatey.org/ --api-key <key>
```

The push needs the API key of your chocolatey.org account, and a new package
waits for a volunteer moderator before it is listed, usually a day or two.

A new version means: bump `version` in `msoa.nuspec`, and the `url`, the
`checksum` and the `MSoA-<version>` path in `tools/chocolateyinstall.ps1`. The
checksum is the sha256 of the release zip `msoa-<version>.zip`.
