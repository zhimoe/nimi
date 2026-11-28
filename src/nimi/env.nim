## Single source of truth for Nimi runtime environment variables and CLI flags.

const
  EnvNimiLib* = "NIMI_LIB"
  EnvNimiDataDir* = "NIMI_DATA_DIR"
  EnvNimiGenerate* = "NIMI_GENERATE"
  EnvNimiDev* = "NIMI_DEV"
  EnvNimiDevUrl* = "NIMI_DEV_URL"
  EnvNimiSmoke* = "NIMI_SMOKE"
  EnvNimiSmokeOut* = "NIMI_SMOKE_OUT"
  EnvNimiAudioSink* = "NIMI_AUDIO_SINK"

  ArgOpenedAtLogin* = "--nimi-opened-at-login"
  ArgSmoke* = "--smoke"
  ArgNimiSmoke* = "--nimi-smoke"
