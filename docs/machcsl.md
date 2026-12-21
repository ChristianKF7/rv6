# Porting the MachCSL xv6 fixes to rv6: what Rust caught and what it didn't

Status: in progress. Branch `machcsl-fixes`.

## Background

In 2026, Kaashoek and Zeldovich verified xv6-riscv against the Sail formal
model of RISC-V, using AI coding agents to write the proofs
([MachCSL paper](https://pdos.csail.mit.edu/6.1810/2026/readings/machcsl.pdf)).
The verification turned up a set of real bugs in xv6 (§11 and §12.1 of the
paper). All of them have since been fixed in
[xv6-riscv](https://github.com/mit-pdos/xv6-riscv).

[rv6](https://github.com/kaist-cp/rv6) is a port of xv6 to Rust, written by
KAIST to use Rust's type system for kernel safety. Upstream development stopped
in 2022, before the MachCSL bugs were found. This fork ports the fixes.

## Goals

1. **Fix the bugs in rv6.** For every MachCSL bug that rv6 still has, port the
   fix and a test that fails before it and passes after.
2. **Measure what Rust bought.** Each bug is a controlled experiment: the same
   kernel design, once in C and once in Rust. For each bug, record whether
   rv6's types prevented it, partly prevented it, or could not have prevented
   it, and why. The result is the table below, with evidence for each verdict.
3. **Keep rv6 building and testable.** Make it build on current hosts (via
   Docker) and make single tests and slow tests easy to run.

Non-goals: new features, and a full port of the MachCSL proofs to Rust.

## Verdicts

Categories:

- **Prevented**: rv6's types make the C bug impossible to write.
- **Structural**: rv6's design avoids it, but no type forbids it.
- **Partial**: Rust changes how the bug fails but does not stop it.
- **Not prevented**: a logic or hardware bug the type system can't see.

| # | Bug (paper §11 / §12.1) | In rv6? | Category | Why | Status |
|---|---|---|---|---|---|
| 1 | `kill(0)` marks an unused process as killed | Yes | Not prevented | Unused slots have pid 0; matching on pid is logic, not types. | Fixed, `3dd3cafe` |
| 2 | No `fence.i` before returning to user space | Yes | Not prevented | Instruction cache coherence is a hardware property, invisible to any language. | Fixed, `cbf3e7db` (RISC-V only) |
| 3 | Inode link count overflow | Yes | Partial | `nlink: i16`. Debug builds panic on overflow (denial of service instead of corruption). Release builds wrap silently to a negative count, and a later `unlink` then hits `assert!(nlink >= 1)` and panics. The fix, `checked_add`, is idiomatic Rust. | Fixed, `cb978033` |
| 4 | Boot code does not set `menvcfg.ADUE` | Yes | Not prevented | Hardware configuration. | Planned |
| 5 | `grep` stops on long lines | Yes | Not prevented | rv6's user programs are still the C ones from xv6. | Planned |
| 6 | Partial `writei` not logged | Yes | Not prevented | A failed copy frees the buffer without `tx.write`. The `Tx` token proves a transaction is open, not that every dirty buffer is logged. | Planned |
| 7 | Creating files in an unlinked directory | Yes | Not prevented | `namex` never checks `nlink`. Filesystem invariant, not a type. | Planned |
| 8 | UART transmit FIFO not synchronized | Yes | Not prevented | `putc_spin` writes the device through `&self` without the lock `flush_output_buffer` holds. Rust models memory ownership, not device registers. | Planned |
| 9 | `iput`/`ialloc` race reuses an inode | Probably not | Structural | rv6 finalizes an inode while holding the arena entry exclusively, so a racing `ialloc` creates a second entry instead. Needs a stress test to confirm. | To verify |
| 10 | Scheduler does not reset `intena` | No | Structural | rv6's idle loop never executes `wfi`, so the path does not exist. | N/A |
| 11 | `freeproc` writes `p->parent` without `wait_lock` | No | Prevented | `parent` is only reachable through a branded `WaitGuard`, so the access without the lock does not compile. | N/A |
| 12 | PID wraparound | Yes | Not prevented | `allocpid` is `AtomicI32::fetch_add`. Atomic arithmetic wraps even in debug builds, so overflow checks don't apply. | Planned |
| 13 | `exec` argument count check | To check | — | rv6 checks `args.len() > MAXARG`; needs comparison with the upstream fix. | To evaluate |

Bugs found in rv6 during this work, not from the paper:

| # | Bug | Category | Status |
|---|---|---|---|
| R1 | Panic messages are never printed. The panic handler sets `panicked` before printing, and `putc_spin` spins forever once `panicked` is set. | Not prevented | Fixed |

### Early reading

- **Rust's clearest win is locking discipline for memory** (bug 11). rv6
  encodes "hold `wait_lock` to touch `parent`" in a type, and the C bug cannot
  be written.
- **That win does not extend to devices** (bug 8). The UART is reached through
  memory-mapped registers that the type system treats as plain `&self` calls,
  so the same class of race survives the port.
- **Integer overflow is only half-covered** (bugs 3, 12). Overflow checks are on
  in debug and off in release, and atomics are never checked. Using
  `checked_*` arithmetic in kernel counters should be the norm.
- **Most bugs are logic or hardware bugs** (1, 2, 4, 6, 7). No type system
  catches these; tests and specifications like MachCSL's are what catch them.
- **Rust can add bugs of its own** (R1). The panic path is new Rust code, and
  it hides every panic message, which makes other bugs harder to diagnose.

This table should help explain to teams adopting Rust which guarantees to
expect from it and which still need testing and verification.

## Validating the fixes

Every fix follows the same steps:

1. **Reproduce.** Port the upstream regression test into `user/usertests.c`
   (or write one), and run it on the unfixed kernel to show it fails. Record the
   failure in the commit message.
2. **Fix.** Port the upstream fix in idiomatic Rust, in both filesystems
   (`ufs` and `lfs`) when the bug is in the filesystem.
3. **Confirm.** The new test passes, and the full `usertests` suite passes in
   release mode. `cargo fmt --check` and `cargo clippy` are clean, and the
   `lfs` build compiles.
4. **One commit per bug**, citing the paper and the upstream commits.

How to run the tests (any host with Docker):

```sh
docker build -t rv6-dev .
# Full suite
docker run --rm -v "$PWD":/rv6 -w /rv6 rv6-dev make qemu USERTEST=yes RUST_MODE=release
# One test
docker run --rm -v "$PWD":/rv6 -w /rv6 rv6-dev ci/run-cmd.sh "usertests killzero"
# Slow test, not in the default list
docker run --rm -e MAKEARGS=RUST_MODE=release -v "$PWD":/rv6 -w /rv6 rv6-dev \
    ci/run-cmd.sh "usertests linkoverflow" 1800
```

Bugs that need more than a usertest:

- **Hardware bugs (2, 4)** can't be observed in QEMU, which keeps the
  instruction cache coherent and sets A/D bits in software. These are
  validated against the RISC-V privileged spec and the upstream fix. Running
  rv6 on the Sail RISC-V emulator, the model MachCSL used, would let us show
  the failure directly.
- **Races (8, 9)** need stress tests: many processes on 3+ CPUs, run
  repeatedly, with the result recorded over N runs rather than one.
- **"Prevented" verdicts (11)** are validated by writing the C bug in Rust and
  showing that it does not compile. That snippet goes in this document.
- **Debug vs. release (3, 12)** are tested in both build modes, since overflow
  behavior differs between them.

## Open questions

- Whether to send these fixes upstream to kaist-cp/rv6, given it is no longer
  maintained.

## Resolved

- In release mode without the nlink fix, `linkoverflow` hung near 32,767 links
  instead of reporting a negative link count. After fixing R1, the same kernel
  prints `panicked at 'unlink: nlink < 1', src/fs/ufs/mod.rs:218:9`: the count
  wrapped to negative, the test's `unlink` hit the assertion, and R1 hid the
  message.
