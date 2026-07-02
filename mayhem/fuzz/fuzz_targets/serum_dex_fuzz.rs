#![no_main]

use libfuzzer_sys::fuzz_target;
use serum_dex::instruction::MarketInstruction;

fuzz_target!(|data: &[u8]| {
    // Fuzz the instruction parser — the main attack surface for on-chain data.
    let _ = MarketInstruction::unpack(data);
});
