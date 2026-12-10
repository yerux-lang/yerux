//! Random bytes for std.crypto on Windows.
//! Input: the getrandom system call (318) in the IR. Output: a stub over `RtlGenRandom` (advapi32.dll, exported as
//! `SystemFunction036`), the system generator, looked up at startup. Not covered: getrandom's flags.
use super::*;

const SYSCALL: i64 = 318;
/// The function pointer's slot, after those of windows_ffi.
const API: i64 = windows_ffi::API_END;
const _: () = assert!(API + 8 <= G_SIZE as i64);

pub(super) fn supports(number: i64) -> bool {
    number == SYSCALL
}

pub(super) struct Stub(usize);

impl Stub {
    /// A stub only for a program that asks for random bytes.
    pub(super) fn new(a: &mut Asm, ir: &IrProgram) -> Option<Self> {
        let used = ir.funcs.iter().any(|f| {
            let numbers = crate::ir::syscall_constants(f);
            f.blocks.iter().flat_map(|b| &b.insts).any(
                |i| matches!(i, Inst::Syscall(_, args) if numbers[args[0]].is_some_and(supports)),
            )
        });
        used.then(|| Self(a.label()))
    }

    pub(super) fn emit_init(&self, a: &mut Asm, data: &mut Vec<Vec<u8>>) {
        let missing = a.label();
        let ready = a.label();
        let library = data.len();
        data.push(b"advapi32.dll\0".to_vec());
        let name = data.len();
        data.push(b"SystemFunction036\0".to_vec());
        a.lea_data(RCX, library);
        a.mov_imm(RDX, 0);
        a.mov_imm(R8, 0x800); // LOAD_LIBRARY_SEARCH_SYSTEM32
        a.call_iat(IMP_LOADLIBRARYEX);
        a.test_rax();
        a.jcc(CC_E, missing);
        a.mov_rr(RCX, RAX);
        a.lea_data(RDX, name);
        a.call_iat(IMP_GETPROCADDRESS);
        a.test_rax();
        a.jcc(CC_E, missing);
        a.gaddr(RCX, API);
        a.st(RCX, 0, RAX);
        a.jmp(ready);
        a.bind(missing);
        a.mov_imm(RCX, 127);
        a.call_iat(IMP_EXITPROCESS);
        a.bind(ready);
    }

    pub(super) fn emit_dispatch(&self, a: &mut Asm) {
        a.cmp_imm(RAX, SYSCALL as i32);
        a.jcc(CC_E, self.0);
    }

    /// getrandom(buffer in rdi, length in rsi) -> length, or a negative errno
    pub(super) fn emit(&self, a: &mut Asm) {
        let (bad, failed, done) = (a.label(), a.label(), a.label());
        a.bind(self.0);
        // Linux preserves these across a system call; a Win64 callee need not
        a.win_prologue(64);
        for (offset, reg) in [(32, RDX), (40, R8), (48, R9), (56, R10)] {
            a.st(RSP, offset, reg);
        }
        a.mov_imm(RAX, 1 << 30); // RtlGenRandom takes a 32-bit length
        a.alu(0x39, RSI, RAX);
        a.jcc(CC_A, bad);
        a.mov_rr(RCX, RDI);
        a.mov_rr(RDX, RSI);
        a.gaddr(RAX, API);
        a.ld(RAX, RAX, 0);
        a.call_r(RAX);
        a.raw(&[0x84, 0xC0]); // test al, al (BOOLEAN)
        a.jcc(CC_E, failed);
        a.mov_rr(RAX, RSI);
        a.jmp(done);
        a.bind(bad);
        a.mov_imm(RAX, -22); // EINVAL
        a.jmp(done);
        a.bind(failed);
        a.mov_imm(RAX, -5); // EIO
        a.bind(done);
        for (offset, reg) in [(32, RDX), (40, R8), (48, R9), (56, R10)] {
            a.ld(reg, RSP, offset);
        }
        a.win_epilogue();
    }
}
