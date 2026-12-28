# Default build configuration for Nimi.
--mm:atomicArc
--threads:on
--path:"src"
# begin Nimble config (version 2)
when withDir(thisDir(), system.fileExists("nimble.paths")):
  include "nimble.paths"
# end Nimble config
