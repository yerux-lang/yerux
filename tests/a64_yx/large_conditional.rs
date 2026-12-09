use super::Asm;

#[test]
fn conditional_branch_relaxes_past_imm19_range() {
    let mut a = Asm::new();
    let far = a.label();
    a.bcond(0, far); // EQ, followed by an inverted short branch and B.
    for _ in 0..(1 << 18) {
        a.emit(0xD503_201F); // nop
    }
    a.bind(far);
    a.finalize(0, 0, &[]);

    let word = |at: usize| u32::from_le_bytes(a.code[at..at + 4].try_into().unwrap());
    assert_eq!(word(0), 0x5400_0041); // b.ne +8
    let branch_words = (a.code.len() / 4 - 1) as u32;
    assert_eq!(word(4), 0x1400_0000 | branch_words);
}
