## @platforms: all
## Tests for opt-in Ed25519-signed auto-updater (`nimi/updater` & `nimi/updater_crypto`):
## - FIPS 180-4 SHA-256 test vectors
## - RFC 8032 §7.1 official Ed25519 test vectors 1, 2, 3 + tamper/malleability rejection
## - SemVer parsing & ordering
## - Manifest signature, downgrade, minVersion, URL validation
## - Atomic swap, permission preservation, post-update healthCheck rollback, and finalize

import std/[json, os, tempfiles, unittest]

import nimi/[updater, updater_crypto]

const
  # RFC 8032 §7.1 Vector 1 public key (used for signed manifest fixtures below)
  TestPubKeyHex = "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a"
  TestPayload = "NIMI-BINARY-V1.2.0-PAYLOAD"
  TestPayloadSha = "f95b4ce5dfc14303ba76d6f53d6012d2e4dd67d94e91a74b400276ebe8c8a810"
  TestSigV120 = "d5443ab087810f08561afa405b7fb6f8e58561ef1360f3c9954aa1368d3328bd32593a5382e21c85a0273da82d8e6ea9845ed96cd55c3864eedf07a4b312a405"
  TestSigV100 = "4b51225169da29bba40fca6972082b395dca59a208c3eee328ef794e936a34dcb21bb0a8f9e2f6f62fa639804c4f34b696f4e4b7ec67921464b577c3750cf501"
  TestSigV200Min150 = "f125e40f61d9e41e1e507eec1a32d7c53a304299f29711b5e55a561c218433cd17e57fb0cc5ef0722ed844ed6d912c34acf3e20a3d975315331a7881a472000d"

suite "updater crypto (FIPS 180-4 SHA-256 & RFC 8032 Ed25519)":
  test "SHA-256 standard vectors":
    check sha256Hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    check sha256Hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    check sha256Hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq") ==
          "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
    check sha256Hex(TestPayload) == TestPayloadSha

  test "RFC 8032 §7.1 Ed25519 test vectors 1, 2, 3":
    # Vector 1: empty message
    check verifyEd25519(
      TestPubKeyHex,
      "",
      "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b")

    # Vector 2: 1-byte message 0x72
    check verifyEd25519(
      "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c",
      "\x72",
      "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00")

    # Vector 3: 2-byte message 0xaf82
    check verifyEd25519(
      "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025",
      "\xaf\x82",
      "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a")

  test "rejects tampered message, tampered signature, wrong key, and non-canonical S":
    const validSig = "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"
    check not verifyEd25519(TestPubKeyHex, "x", validSig)
    check not verifyEd25519(
      "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c",
      "", validSig)
    var badSig = validSig
    badSig[0] = 'f'
    check not verifyEd25519(TestPubKeyHex, "", badSig)
    # Non-canonical S (high byte 0x10..0xff >= L)
    let nonCanonSig = validSig[0 ..< 64] &
                      "edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010"
    check not verifyEd25519(TestPubKeyHex, "", nonCanonSig)

suite "updater manifest & atomic rollback":
  test "SemVer parsing and comparison":
    check isNewerVersion("1.2.0", "1.1.9")
    check isNewerVersion("v2.0.0", "1.9.9")
    check isNewerVersion("1.0.0", "1.0.0-rc1")
    check not isNewerVersion("1.0.0", "1.0.0")
    check not isNewerVersion("0.9.0", "1.0.0")
    check not parseSemVer("bad").ok

  test "parseAndVerifyManifest validates signature, version, minVersion, and URL":
    let validJson = $(%*{
      "version": "1.2.0",
      "url": "https://releases.nimi.dev/app-1.2.0.bin",
      "sha256": TestPayloadSha,
      "size": TestPayload.len,
      "minVersion": "1.0.0",
      "signature": TestSigV120,
    })
    let res = parseAndVerifyManifest(validJson, TestPubKeyHex, "1.0.0")
    check res.status == ucUpdateAvailable
    check res.manifest.version == "1.2.0"

    # Already up to date / downgrade rejected.
    let sameRes = parseAndVerifyManifest(validJson, TestPubKeyHex, "1.2.0")
    check sameRes.status == ucUpToDate
    let olderJson = $(%*{
      "version": "1.0.0",
      "url": "https://releases.nimi.dev/app-1.0.0.bin",
      "sha256": TestPayloadSha,
      "size": TestPayload.len,
      "minVersion": "",
      "signature": TestSigV100,
    })
    check parseAndVerifyManifest(olderJson, TestPubKeyHex, "1.1.0").status == ucUpToDate

    # minVersion not met.
    let minJson = $(%*{
      "version": "2.0.0",
      "url": "https://releases.nimi.dev/app-2.0.0.bin",
      "sha256": TestPayloadSha,
      "size": TestPayload.len,
      "minVersion": "1.5.0",
      "signature": TestSigV200Min150,
    })
    check parseAndVerifyManifest(minJson, TestPubKeyHex, "1.2.0").status == ucMinVersionNotMet

    # Tampered URL fails signature.
    let tamperedJson = $(%*{
      "version": "1.2.0",
      "url": "https://evil.example/app-1.2.0.bin",
      "sha256": TestPayloadSha,
      "size": TestPayload.len,
      "minVersion": "1.0.0",
      "signature": TestSigV120,
    })
    check parseAndVerifyManifest(tamperedJson, TestPubKeyHex, "1.0.0").status == ucInvalidSignature

    # Plaintext remote http:// rejected before crypto.
    let httpJson = $(%*{
      "version": "1.2.0",
      "url": "http://releases.nimi.dev/app-1.2.0.bin",
      "sha256": TestPayloadSha,
      "size": TestPayload.len,
      "minVersion": "1.0.0",
      "signature": TestSigV120,
    })
    check parseAndVerifyManifest(httpJson, TestPubKeyHex, "1.0.0").status == ucInvalidManifest

  test "applyUpdate verifies payload, swaps atomically, and rolls back on healthCheck failure":
    let dir = createTempDir("nimi-updater-test-", "")
    defer: removeDir(dir)
    let target = dir / "app.bin"
    let staged = dir / "app.bin.staged"
    writeFile(target, "OLD-BINARY-V1.0.0")
    setFilePermissions(target, {fpUserRead, fpUserWrite, fpUserExec})
    let origPerms = getFilePermissions(target)

    let manifest = UpdateManifest(
      version: "1.2.0",
      url: "https://releases.nimi.dev/app-1.2.0.bin",
      sha256: TestPayloadSha,
      size: int64(TestPayload.len),
      minVersion: "1.0.0",
      signature: TestSigV120,
    )

    # 1. Corrupt staged payload is rejected without touching target.
    writeFile(staged, "CORRUPTED-PAYLOAD-BYTES!!!")
    let badRes = applyUpdate(target, staged, manifest, TestPubKeyHex, "1.0.0")
    check badRes.status == uaRejected
    check readFile(target) == "OLD-BINARY-V1.0.0"

    # 2. Failed healthCheck triggers automatic rollback to original binary.
    writeFile(staged, TestPayload)
    let rbRes = applyUpdate(
      target, staged, manifest, TestPubKeyHex, "1.0.0",
      healthCheck = proc(newPath: string): bool =
        check readFile(newPath) == TestPayload
        false)
    check rbRes.status == uaRolledBack
    check readFile(target) == "OLD-BINARY-V1.0.0"

    # 3. Healthy update swaps in new binary, preserves permissions, and finalize cleans .prev.
    writeFile(staged, TestPayload)
    let okRes = applyUpdate(
      target, staged, manifest, TestPubKeyHex, "1.0.0",
      healthCheck = proc(newPath: string): bool =
        readFile(newPath) == TestPayload)
    check okRes.status == uaApplied
    check readFile(target) == TestPayload
    check getFilePermissions(target) == origPerms
    check fileExists(okRes.backupPath)
    finalizeUpdate(target, okRes.backupPath)
    check not fileExists(okRes.backupPath)
