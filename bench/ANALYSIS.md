# Benchmark analysis

The benchmark programs exercise arithmetic, allocation, collections, strings and numeric loops. Inspect generated IR with `yerux ir FILE.yx` and native code with `objdump -d` when investigating a regression.

Interpret timings as local measurements. They vary with processor, operating system, memory pressure and frequency scaling; use repeated runs on the same host and compare medians alongside spread.
