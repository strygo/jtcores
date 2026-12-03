# Experimental 96 MiB graphics profile (patch 0024, CPS2_GFX96)

Built on the shared core 1eace3bd6 (`jtcps2-cpsplus_20261125`) with
`CPS2_GFX96` and `JTFRAME_BA1_LEN=64`. Not the shared core: the rbf is named
`jtcps2-cpsplus-gfx96_<date>.rbf`, so it never matches the `jtcps2-cpsplus`
binding; MRAs that want it name `jtcps2-cpsplus-gfx96`.

A native image with header version 4 (bytes 12..15 `43 32 04 07`, `C2EX`
version 4) declares 16 MiB of QSound samples and 96 MiB of graphics. The
loader stores the samples in SDRAM bank 0 bytes 16..32 MiB and graphics
library bytes 64..96 MiB (plane 2) in bank 1. Each object entry stores a
two-bit graphics selector, {CPU A13, CPU A14} of its last write to the
object window: plane 0/1 are the shipped 64 MiB library, plane 2 reads bank
1, plane 3 draws transparent. Bank 1 uses 64-bit bursts so plane 2 shares the
object slot of banks 2/3. `jtcps2_ram1_6slots` is `jtframe_ram1_5slots` plus a
lowest-priority sample slot.

Without the version 4 header every image loads and runs as on 1eace3bd6:
A13 stays a mirror and samples stay in bank 1. Without `CPS2_GFX96` every
changed file preprocesses byte-identically to 1eace3bd6. Simulation only;
no hardware approval.
