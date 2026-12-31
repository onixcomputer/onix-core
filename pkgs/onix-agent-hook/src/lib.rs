#![forbid(unsafe_code)]

//! Pure Functional Core library for `onix-agent-hook`.
//! Zero filesystem, network, clock, or environment I/O.

pub mod blake3;
pub mod core;
pub mod guard_compiler;
pub mod json;
