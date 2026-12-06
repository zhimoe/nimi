# M1 defaults. The memory manager is revisited at the end of M1 with a real
# IPC benchmark; see docs/00-feasibility.md §5.4.
--mm:atomicArc
--threads:on
--path:"src"
# begin Nimble config (version 2)
when withDir(thisDir(), system.fileExists("nimble.paths")):
  include "nimble.paths"
# end Nimble config
