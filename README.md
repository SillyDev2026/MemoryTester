# MemoryTest

**MemoryTest v1.1.0** is a Luau memory benchmarking module for Roblox that measures how much Luau heap your values retain, how much temporary allocation they create, how quickly they are built, and how noisy the surrounding heap is during a test.

It is designed for comparing data representations such as tables, buffers, strings, arrays, packed structures, compression outputs, and other reusable Roblox/Luau data formats.

## Features

- Measures **immediate heap allocation** per object.
- Measures **retained Luau heap** per object after settling.
- Measures **temporary allocation** that disappears while objects remain alive.
- Measures **released heap** after test objects are discarded.
- Measures **build time** in microseconds per object.
- Measures **build throughput** in objects per second.
- Uses repeated heap samples to reduce noisy measurements.
- Reports baseline, retained, and release sampling noise.
- Calculates mean, median, minimum, maximum, range, standard deviation, and P95.
- Supports optional value verification.
- Supports optional logical-size reporting.
- Compares multiple benchmark results and ranks them by retained heap.
- Provides standalone memory snapshots and snapshot deltas.
- Strictly typed with Luau `--!strict`.

## Installation

Create a `ModuleScript` named `MemoryTest`, paste the module source into it, and require it from your test script.

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MemoryTest = require(ReplicatedStorage.MemoryTest)

print(MemoryTest.Version())
-- 1.1.0
```

MemoryTest is intended for development and benchmarking code. It should not be required for normal gameplay unless you specifically need its snapshot utilities at runtime.

## Quick Start

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MemoryTest = require(ReplicatedStorage.MemoryTest)

local result = MemoryTest.Run("Simple Table", function(i)
	return {
		Coins = i,
		Level = 10,
		Xp = 400,
		Rebirths = 13,
	}
end)

print("Retained median:", MemoryTest.FormatBytes(result.Retained.Median))
print("Build median:", result.BuildMicroseconds.Median, "us/object")
```

`MemoryTest.Run` prints the benchmark automatically unless `Print = false` is supplied.

## Example Output

A run prints information in this general format:

```text
################################################################
# MemoryTest v1.1.0
################################################################
Test: Simple Table
Objects per round: 25000
Rounds: 5

PER-OBJECT LUAU HEAP
Immediate            median=...
Retained             median=...
Temporary            median=...
Released             median=...

Build: median ... us/object | mean ... us/object | throughput ...

SAMPLING NOISE
Baseline median ... | retained median ... | release median ...

ROUNDS
Round 1 | immediate ... | retained ... | temp ... | released ...
...
################################################################
```

Exact values depend on the object being tested, Roblox Studio/runtime state, garbage-collector activity, and other allocations occurring during the benchmark.

## Benchmarking Multiple Representations

One of the main uses of MemoryTest is comparing multiple ways to represent the same data.

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MemoryTest = require(ReplicatedStorage.MemoryTest)

local tableResult = MemoryTest.Run("Table", function(i)
	return {
		Coins = i,
		Level = 10,
	}
end, {
	Print = false,
})

local arrayResult = MemoryTest.Run("Array", function(i)
	return {i, 10}
end, {
	Print = false,
})

local bufferResult = MemoryTest.Run("Buffer", function(i)
	local value = buffer.create(8)
	buffer.writeu32(value, 0, i)
	buffer.writeu32(value, 4, 10)
	return value
end, {
	Print = false,
	Size = function(value)
		return buffer.len(value)
	end,
})

MemoryTest.Compare({
	tableResult,
	arrayResult,
	bufferResult,
})
```

`Compare` sorts the supplied results from lowest to highest retained median heap. If two results have exactly the same retained median, lower median build time wins the tie.

## `MemoryTest.Run`

```lua
MemoryTest.Run(
	name: string,
	factory: (number) -> any,
	options: Options?
): Result
```

Runs a multi-round memory benchmark.

The factory receives the current object index and must return a non-`nil` value.

```lua
local result = MemoryTest.Run("Vector Data", function(i)
	return {
		X = i,
		Y = i * 2,
		Z = i * 3,
	}
end)
```

### Options

| Option | Type | Default | Description |
| --- | --- | ---: | --- |
| `Count` | `number?` | `25000` | Number of objects created per round. |
| `Rounds` | `number?` | `5` | Number of measured rounds. |
| `Warmup` | `number?` | `256` | Factory calls performed before measurement. |
| `SettleFrames` | `number?` | `6` | Frames waited around live-object measurements. |
| `ReleaseFrames` | `number?` | `8` | Frames waited after releasing measured objects. |
| `Samples` | `number?` | `3` | Heap samples used by stable snapshot measurements. |
| `SampleFrames` | `number?` | `1` | Frames waited between stable heap samples. |
| `Print` | `boolean?` | `true` | Whether `Run` automatically calls `PrintResult`. |
| `Verify` | `((value: any) -> ())?` | `nil` | Optional callback used to verify a representative value. |
| `Size` | `((value: any) -> number?)?` | `nil` | Optional callback that reports logical size in bytes. |

Numeric options are normalized to integers and must be finite. Options that represent counts are clamped to their supported minimums.

## Full Options Example

```lua
local result = MemoryTest.Run("Packed Data", function(i)
	local data = buffer.create(6)
	buffer.writeu32(data, 0, i)
	buffer.writeu16(data, 4, 10)
	return data
end, {
	Count = 50_000,
	Rounds = 8,
	Warmup = 1_000,
	SettleFrames = 6,
	ReleaseFrames = 8,
	Samples = 4,
	SampleFrames = 1,
	Print = true,

	Verify = function(value)
		assert(buffer.len(value) == 6)
	end,

	Size = function(value)
		return buffer.len(value)
	end,
})
```

## Logical Size

The optional `Size` callback lets MemoryTest compare retained Luau heap against the logical size of one representative object.

```lua
local result = MemoryTest.Run("12-byte Buffer", function(i)
	local value = buffer.create(12)
	buffer.writef64(value, 0, i)
	buffer.writeu32(value, 8, i)
	return value
end, {
	Size = function(value)
		return buffer.len(value)
	end,
})

print(result.LogicalBytes)
print(result.RetainedToLogicalRatio)
```

If logical size is available and greater than zero, MemoryTest calculates:

```text
retained median heap / logical bytes
```

This does **not** mean Roblox internally stores the value using exactly that many bytes. It is a comparison between the measured Luau heap cost and the logical byte size supplied by your callback.

## Verification

`Verify` runs on a representative object from each round.

```lua
MemoryTest.Run("Encoded Value", function(i)
	return tostring(i)
end, {
	Verify = function(value)
		assert(typeof(value) == "string")
	end,
})
```

Use this when two implementations need to be checked for equivalent structure, valid encoding, expected length, or another invariant while benchmarking.

Keep verification lightweight because it occurs during every measured round.

## Result Structure

`MemoryTest.Run` returns a `Result` table.

```lua
export type Result = {
	Name: string,
	Count: number,
	Rounds: number,

	Immediate: Summary,
	Retained: Summary,
	Temporary: Summary,
	Released: Summary,
	BuildMicroseconds: Summary,
	BuildObjectsPerSecond: Summary,

	BaselineNoiseBytes: Summary,
	RetainedNoiseBytes: Summary,
	ReleaseNoiseBytes: Summary,

	LogicalBytes: number?,
	RetainedToLogicalRatio: number?,
	RoundResults: {RoundResult},
}
```

### Summary Fields

Every summary contains:

| Field | Meaning |
| --- | --- |
| `Mean` | Arithmetic average across rounds. |
| `Median` | Middle value after sorting the measurements. |
| `Min` | Lowest measured value. |
| `Max` | Highest measured value. |
| `Range` | `Max - Min`. |
| `StdDev` | Population standard deviation. |
| `P95` | 95th-percentile sample using the benchmark's nearest-rank index. |

For normal comparisons, the **median** is usually the most useful first value to inspect because a single noisy round has less influence on it than on the mean.

## Measurement Types

### Immediate

Heap growth measured immediately after all objects have been created.

This can include both memory retained by the values and temporary allocations created during construction.

### Retained

Heap growth measured after the objects remain alive for the configured settling period.

This is the primary metric used by `MemoryTest.Compare`.

### Temporary

Calculated as:

```text
max(0, immediate heap - retained heap)
```

This represents allocation that was visible immediately after construction but disappeared while the measured objects were still alive.

### Released

Heap reduction observed after the measured holder and representative sample are released and the benchmark waits for the configured release period.

### Build Time

The elapsed time spent calling the factory for all measured objects, converted to microseconds per object.

### Throughput

The number of factory-created objects per second:

```text
object count / build seconds
```

## Sampling Noise

MemoryTest v1.1.0 adds stable heap sampling.

For baseline, retained, and release measurements, MemoryTest takes multiple heap snapshots. The snapshot with the lowest observed `gcinfo()` heap is used for the measurement, while the range between the highest and lowest sample is stored as sampling noise.

Available summaries:

```lua
result.BaselineNoiseBytes
result.RetainedNoiseBytes
result.ReleaseNoiseBytes
```

Example:

```lua
print(
	"Baseline noise:",
	MemoryTest.FormatBytes(result.BaselineNoiseBytes.Median)
)
```

Large noise relative to the total measured allocation is a sign that the result should be treated cautiously or rerun with a larger `Count`.

## Snapshots

You can use MemoryTest outside of `Run` for simple before/after snapshots.

```lua
local before = MemoryTest.Snapshot("Before")

local values = {}
for i = 1, 100_000 do
	values[i] = {i, i * 2}
end

local after = MemoryTest.Snapshot("After")

MemoryTest.PrintSnapshot(before)
MemoryTest.PrintSnapshot(after)
```

By default a public snapshot includes:

- `gcinfo()` Luau heap.
- Roblox `LuaHeap` developer memory tag when available.
- Total Roblox memory when available.
- `os.clock()` timestamp.

You can skip the Roblox `Stats` calls:

```lua
local snapshot = MemoryTest.Snapshot("Fast Snapshot", false)
```

In that case `LuaHeapTagMB` and `TotalMemoryMB` are `nil`.

## Snapshot Delta

`MemoryTest.Delta` calculates the difference between two snapshots.

```lua
local before = MemoryTest.Snapshot("Before")

local data = table.create(10_000)
for i = 1, 10_000 do
	data[i] = tostring(i)
end

local after = MemoryTest.Snapshot("After")
local delta = MemoryTest.Delta(before, after)

print("Elapsed:", delta.ElapsedSeconds)
print("Heap delta:", MemoryTest.FormatBytes(delta.LuaHeapBytes))
```

Returned fields:

```lua
export type SnapshotDelta = {
	ElapsedSeconds: number,
	LuaHeapKB: number,
	LuaHeapBytes: number,
	LuaHeapTagMB: number?,
	TotalMemoryMB: number?,
}
```

The optional Roblox-memory differences are only available when both input snapshots contain those values.

## Formatting Helpers

### `FormatBytes`

```lua
MemoryTest.FormatBytes(500)
-- "500.00 B"

MemoryTest.FormatBytes(2048)
-- "2.000 KB"
```

Automatically formats values as bytes, KB, MB, or GB.

### `FormatRate`

```lua
MemoryTest.FormatRate(1_250_000)
-- "1.250M/s"
```

Automatically formats rates using `/s`, `K/s`, `M/s`, or `B/s`.

## Comparing Results

```lua
local sorted = MemoryTest.Compare({
	resultA,
	resultB,
	resultC,
})
```

The function:

1. Clones the supplied result array.
2. Sorts it by median retained heap.
3. Uses median build time as a tie-breaker.
4. Prints retained, immediate, temporary, build-time, and throughput values.
5. Prints the lowest-retained-heap winner.
6. Reports how much more retained heap each result uses relative to the winner when the winner is above zero bytes.
7. Returns the sorted result array.

The original input table is not sorted in place.

## Round-Level Data

Every individual round is available through:

```lua
result.RoundResults
```

A round contains:

```lua
export type RoundResult = {
	Round: number,
	ImmediateBytes: number,
	RetainedBytes: number,
	TemporaryBytes: number,
	ReleasedBytes: number,

	ImmediateBytesPerObject: number,
	RetainedBytesPerObject: number,
	TemporaryBytesPerObject: number,
	ReleasedBytesPerObject: number,

	BuildMicrosecondsPerObject: number,
	BuildObjectsPerSecond: number,
	LogicalBytes: number?,

	BaselineNoiseBytes: number,
	RetainedNoiseBytes: number,
	ReleaseNoiseBytes: number,
}
```

This is useful for custom reporting, charts, regression tests, or filtering unusually noisy rounds.

## Recommended Benchmark Practices

Memory benchmarks are sensitive to unrelated allocations. For more useful results:

- Benchmark one thing at a time.
- Avoid running heavy plugins, loops, networking tests, or unrelated scripts during the measurement.
- Use a large enough `Count` that the allocation being measured is much larger than background heap noise.
- Use multiple rounds.
- Keep factories deterministic when possible.
- Use the same `Count`, `Rounds`, and settling configuration when comparing implementations.
- Prefer median retained heap as the primary memory comparison.
- Check the sampling-noise values before trusting very small differences.
- Rerun close benchmarks instead of treating a tiny one-run advantage as conclusive.
- Test the representation you actually intend to use in production.

## Why Objects Are Held Alive

During a round, MemoryTest stores every factory result in a preallocated holder table.

This prevents the objects from becoming unreachable before the retained-memory measurement. The holder is populated with placeholder values before the baseline snapshot so its normal array capacity is not intentionally counted as newly allocated object memory during the measured construction loop.

After the retained snapshot, the holder is released so MemoryTest can observe how much heap later disappears.

## Understanding `gcinfo()` Measurements

MemoryTest's per-object benchmark calculations are based on `gcinfo()` Luau heap readings.

The values should be treated as **runtime measurements**, not exact low-level object-layout guarantees. Garbage collection, allocator behavior, engine internals, neighboring allocations, and execution timing can influence results.

MemoryTest reduces some of this uncertainty with repeated rounds, stable heap samples, median reporting, and explicit sampling-noise metrics, but it cannot remove every source of runtime variance.

## API Reference

### Benchmarking

```lua
MemoryTest.Run(name, factory, options?) -> Result
MemoryTest.Compare(results) -> {Result}
MemoryTest.PrintResult(result)
```

### Snapshots

```lua
MemoryTest.Snapshot(label?, includeRobloxStats?) -> Snapshot
MemoryTest.Delta(before, after) -> SnapshotDelta
MemoryTest.PrintSnapshot(snapshot)
```

### Formatting

```lua
MemoryTest.FormatBytes(bytes) -> string
MemoryTest.FormatRate(value) -> string
```

### Version

```lua
MemoryTest.Version() -> string
```

## v1.1.0

MemoryTest v1.1.0 expands the original benchmark system with improved stability and richer statistics.

### Added

- Stable multi-sample heap snapshots.
- `Samples` benchmark option.
- `SampleFrames` benchmark option.
- Baseline sampling-noise tracking.
- Retained sampling-noise tracking.
- Release sampling-noise tracking.
- `Range` summary statistic.
- `StdDev` summary statistic.
- `P95` summary statistic.
- Build throughput measurements.
- `BuildObjectsPerSecond` result summaries.
- `MemoryTest.FormatRate`.
- `MemoryTest.Delta`.
- `SnapshotDelta` type.
- `RetainedToLogicalRatio` stored directly in the result.
- `Compare` now returns its sorted result array.

### Improved

- Internal benchmark snapshots avoid Roblox `Stats` calls during the primary heap measurements.
- Numeric option validation rejects non-finite values.
- `Verify` and `Size` option types are validated at runtime.
- `Size` results must be finite and non-negative when present.
- Empty benchmark names are rejected.
- Comparison output now includes throughput.
- Exact retained-memory ties are broken by median build time.
- Comparison output includes percentage overhead relative to the winner.

## Version

Current version:

```text
1.1.0
```

```lua
print(MemoryTest.Version())
-- 1.1.0
```

---

MemoryTest is built for repeatable Roblox/Luau memory experiments where you want more information than a single before/after heap reading.
