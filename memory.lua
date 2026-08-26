--!native
--!optimize 2

local Stats = game:GetService("Stats")

local MemoryTest = {}

local VERSION = "1.1.0"
local BYTES_PER_KB = 1024
local BYTES_PER_MB = 1024 * 1024
local BYTES_PER_GB = 1024 * 1024 * 1024

export type Snapshot = {
	Label: string,
	Time: number,
	LuaHeapKB: number,
	LuaHeapBytes: number,
	LuaHeapTagMB: number?,
	TotalMemoryMB: number?,
}

export type SnapshotDelta = {
	ElapsedSeconds: number,
	LuaHeapKB: number,
	LuaHeapBytes: number,
	LuaHeapTagMB: number?,
	TotalMemoryMB: number?,
}

export type Summary = {
	Mean: number,
	Median: number,
	Min: number,
	Max: number,
	Range: number,
	StdDev: number,
	P95: number,
}

export type Options = {
	Count: number?,
	Rounds: number?,
	Warmup: number?,
	SettleFrames: number?,
	ReleaseFrames: number?,
	Samples: number?,
	SampleFrames: number?,
	Print: boolean?,
	Verify: ((value: any) -> ())?,
	Size: ((value: any) -> number?)?,
}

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

local function safeLuaHeapTagMB(): number?
	local ok, result = pcall(function()
		return Stats:GetMemoryUsageMbForTag(Enum.DeveloperMemoryTag.LuaHeap)
	end)

	if ok and typeof(result) == "number" then
		return result
	end

	return nil
end

local function safeTotalMemoryMB(): number?
	local ok, result = pcall(function()
		return Stats:GetTotalMemoryUsageMb()
	end)

	if ok and typeof(result) == "number" then
		return result
	end

	return nil
end

local function settle(frames: number)
	for _ = 1, frames do
		task.wait()
	end
end

local function normalizeInteger(value: any, defaultValue: number, minimum: number, name: string): number
	if value == nil then
		return defaultValue
	end

	assert(typeof(value) == "number", string.format("MemoryTest: %s must be a number", name))
	assert(value == value and value > -math.huge and value < math.huge, string.format("MemoryTest: %s must be finite", name))

	return math.max(minimum, math.floor(value))
end

local function summarize(values: {number}): Summary
	assert(#values > 0, "MemoryTest: cannot summarize an empty result set")

	local sorted = table.clone(values)
	table.sort(sorted)

	local total = 0
	for _, value in ipairs(values) do
		total += value
	end

	local count = #sorted
	local mean = total / count
	local median: number

	if count % 2 == 1 then
		median = sorted[(count + 1) // 2]
	else
		local upper = count // 2 + 1
		median = (sorted[upper - 1] + sorted[upper]) / 2
	end

	local variance = 0
	for _, value in ipairs(values) do
		local difference = value - mean
		variance += difference * difference
	end
	variance /= count

	local p95Index = math.clamp(math.ceil(count * 0.95), 1, count)

	return {
		Mean = mean,
		Median = median,
		Min = sorted[1],
		Max = sorted[count],
		Range = sorted[count] - sorted[1],
		StdDev = math.sqrt(variance),
		P95 = sorted[p95Index],
	}
end

local function isFiniteNonNegative(value: number): boolean
	return value == value and value >= 0 and value < math.huge
end

function MemoryTest.FormatBytes(bytes: number): string
	local absolute = math.abs(bytes)

	if absolute >= BYTES_PER_GB then
		return string.format("%.3f GB", bytes / BYTES_PER_GB)
	elseif absolute >= BYTES_PER_MB then
		return string.format("%.3f MB", bytes / BYTES_PER_MB)
	elseif absolute >= BYTES_PER_KB then
		return string.format("%.3f KB", bytes / BYTES_PER_KB)
	end

	return string.format("%.2f B", bytes)
end

function MemoryTest.FormatRate(value: number): string
	local absolute = math.abs(value)

	if absolute >= 1_000_000_000 then
		return string.format("%.3fB/s", value / 1_000_000_000)
	elseif absolute >= 1_000_000 then
		return string.format("%.3fM/s", value / 1_000_000)
	elseif absolute >= 1_000 then
		return string.format("%.3fK/s", value / 1_000)
	end

	return string.format("%.3f/s", value)
end

function MemoryTest.Snapshot(label: string?, includeRobloxStats: boolean?): Snapshot
	local heapKB = gcinfo()
	local includeStats = includeRobloxStats ~= false

	return {
		Label = label or "Snapshot",
		Time = os.clock(),
		LuaHeapKB = heapKB,
		LuaHeapBytes = heapKB * BYTES_PER_KB,
		LuaHeapTagMB = if includeStats then safeLuaHeapTagMB() else nil,
		TotalMemoryMB = if includeStats then safeTotalMemoryMB() else nil,
	}
end

function MemoryTest.Delta(before: Snapshot, after: Snapshot): SnapshotDelta
	local luaHeapTagMB: number? = nil
	local totalMemoryMB: number? = nil

	if before.LuaHeapTagMB ~= nil and after.LuaHeapTagMB ~= nil then
		luaHeapTagMB = after.LuaHeapTagMB - before.LuaHeapTagMB
	end

	if before.TotalMemoryMB ~= nil and after.TotalMemoryMB ~= nil then
		totalMemoryMB = after.TotalMemoryMB - before.TotalMemoryMB
	end

	return {
		ElapsedSeconds = after.Time - before.Time,
		LuaHeapKB = after.LuaHeapKB - before.LuaHeapKB,
		LuaHeapBytes = after.LuaHeapBytes - before.LuaHeapBytes,
		LuaHeapTagMB = luaHeapTagMB,
		TotalMemoryMB = totalMemoryMB,
	}
end

local function stableHeapSnapshot(label: string, samples: number, sampleFrames: number): (Snapshot, number)
	local best = MemoryTest.Snapshot(label, false)
	local minimum = best.LuaHeapBytes
	local maximum = best.LuaHeapBytes

	for _ = 2, samples do
		settle(sampleFrames)

		local current = MemoryTest.Snapshot(label, false)
		minimum = math.min(minimum, current.LuaHeapBytes)
		maximum = math.max(maximum, current.LuaHeapBytes)

		if current.LuaHeapBytes < best.LuaHeapBytes then
			best = current
		end
	end

	return best, maximum - minimum
end

function MemoryTest.PrintSnapshot(snapshot: Snapshot)
	print("")
	print("============================================================")
	print(snapshot.Label)
	print("============================================================")
	print(string.format("Luau heap (gcinfo): %.3f KB", snapshot.LuaHeapKB))

	if snapshot.LuaHeapTagMB ~= nil then
		print(string.format("LuaHeap memory tag: %.3f MB", snapshot.LuaHeapTagMB))
	end

	if snapshot.TotalMemoryMB ~= nil then
		print(string.format("Total Roblox memory: %.3f MB", snapshot.TotalMemoryMB))
	end
end

local function printSummary(label: string, summary: Summary)
	print(string.format(
		"%-20s median=%-12s mean=%-12s min=%-12s max=%-12s sd=%s",
		label,
		MemoryTest.FormatBytes(summary.Median),
		MemoryTest.FormatBytes(summary.Mean),
		MemoryTest.FormatBytes(summary.Min),
		MemoryTest.FormatBytes(summary.Max),
		MemoryTest.FormatBytes(summary.StdDev)
		))
end

function MemoryTest.PrintResult(result: Result)
	print("")
	print("################################################################")
	print("# MemoryTest v" .. VERSION)
	print("################################################################")
	print("Test:", result.Name)
	print("Objects per round:", result.Count)
	print("Rounds:", result.Rounds)

	if result.LogicalBytes ~= nil then
		print("Logical size:", MemoryTest.FormatBytes(result.LogicalBytes))
	end

	print("")
	print("PER-OBJECT LUAU HEAP")
	printSummary("Immediate", result.Immediate)
	printSummary("Retained", result.Retained)
	printSummary("Temporary", result.Temporary)
	printSummary("Released", result.Released)

	print("")
	print(string.format(
		"Build: median %.3f us/object | mean %.3f us/object | throughput %s",
		result.BuildMicroseconds.Median,
		result.BuildMicroseconds.Mean,
		MemoryTest.FormatRate(result.BuildObjectsPerSecond.Median)
		))

	if result.RetainedToLogicalRatio ~= nil then
		print(string.format(
			"Retained heap / logical size: %.3fx",
			result.RetainedToLogicalRatio
			))
	end

	print("")
	print("SAMPLING NOISE")
	print(string.format(
		"Baseline median %s | retained median %s | release median %s",
		MemoryTest.FormatBytes(result.BaselineNoiseBytes.Median),
		MemoryTest.FormatBytes(result.RetainedNoiseBytes.Median),
		MemoryTest.FormatBytes(result.ReleaseNoiseBytes.Median)
		))

	print("")
	print("ROUNDS")

	for _, round in ipairs(result.RoundResults) do
		local logical = ""

		if round.LogicalBytes ~= nil then
			logical = " | logical " .. MemoryTest.FormatBytes(round.LogicalBytes)
		end

		print(string.format(
			"Round %d | immediate %s | retained %s | temp %s | released %s | %.3f us/object | %s%s",
			round.Round,
			MemoryTest.FormatBytes(round.ImmediateBytesPerObject),
			MemoryTest.FormatBytes(round.RetainedBytesPerObject),
			MemoryTest.FormatBytes(round.TemporaryBytesPerObject),
			MemoryTest.FormatBytes(round.ReleasedBytesPerObject),
			round.BuildMicrosecondsPerObject,
			MemoryTest.FormatRate(round.BuildObjectsPerSecond),
			logical
			))
	end

	print("################################################################")
end

function MemoryTest.Run(name: string, factory: (number) -> any, options: Options?): Result
	assert(typeof(name) == "string", "MemoryTest.Run: name must be a string")
	assert(name ~= "", "MemoryTest.Run: name cannot be empty")
	assert(typeof(factory) == "function", "MemoryTest.Run: factory must be a function")

	local count = normalizeInteger(options and options.Count, 25_000, 1, "Count")
	local rounds = normalizeInteger(options and options.Rounds, 5, 1, "Rounds")
	local warmup = normalizeInteger(options and options.Warmup, 256, 0, "Warmup")
	local settleFrames = normalizeInteger(options and options.SettleFrames, 6, 0, "SettleFrames")
	local releaseFrames = normalizeInteger(options and options.ReleaseFrames, 8, 0, "ReleaseFrames")
	local samples = normalizeInteger(options and options.Samples, 3, 1, "Samples")
	local sampleFrames = normalizeInteger(options and options.SampleFrames, 1, 0, "SampleFrames")

	local shouldPrint = options == nil or options.Print ~= false
	local verify = options and options.Verify or nil
	local size = options and options.Size or nil

	if verify ~= nil then
		assert(typeof(verify) == "function", "MemoryTest.Run: Verify must be a function")
	end

	if size ~= nil then
		assert(typeof(size) == "function", "MemoryTest.Run: Size must be a function")
	end

	for i = 1, warmup do
		factory(i)
	end

	settle(math.max(2, settleFrames))

	local immediateValues: {number} = {}
	local retainedValues: {number} = {}
	local temporaryValues: {number} = {}
	local releasedValues: {number} = {}
	local buildValues: {number} = {}
	local throughputValues: {number} = {}
	local baselineNoiseValues: {number} = {}
	local retainedNoiseValues: {number} = {}
	local releaseNoiseValues: {number} = {}
	local roundResults: {RoundResult} = {}

	local representativeLogicalBytes: number? = nil

	for round = 1, rounds do
		local holder = table.create(count)

		for i = 1, count do
			holder[i] = false
		end

		settle(settleFrames)

		local before, baselineNoiseBytes = stableHeapSnapshot("Before", samples, sampleFrames)
		local startTime = os.clock()

		for i = 1, count do
			local object = factory(i)

			assert(
				object ~= nil,
				"MemoryTest.Run: factory must return a non-nil value"
			)

			holder[i] = object
		end

		local buildSeconds = os.clock() - startTime
		local immediate = MemoryTest.Snapshot("Immediate", false)
		local sample = holder[1]

		if verify ~= nil then
			verify(sample)
		end

		local logicalBytes: number? = nil

		if size ~= nil then
			logicalBytes = size(sample)

			if logicalBytes ~= nil then
				assert(
					typeof(logicalBytes) == "number" and isFiniteNonNegative(logicalBytes),
					"MemoryTest.Run: Size must return nil or a finite non-negative number"
				)

				if representativeLogicalBytes == nil then
					representativeLogicalBytes = logicalBytes
				end
			end
		end

		settle(settleFrames)
		assert(holder[1] ~= nil)

		local retained, retainedNoiseBytes = stableHeapSnapshot("Retained", samples, sampleFrames)

		local immediateBytes = math.max(0, immediate.LuaHeapBytes - before.LuaHeapBytes)
		local retainedBytes = math.max(0, retained.LuaHeapBytes - before.LuaHeapBytes)
		local temporaryBytes = math.max(0, immediateBytes - retainedBytes)

		holder = nil
		sample = nil

		settle(releaseFrames)

		local afterRelease, releaseNoiseBytes = stableHeapSnapshot("After release", samples, sampleFrames)
		local releasedBytes = math.max(0, retained.LuaHeapBytes - afterRelease.LuaHeapBytes)

		local immediatePerObject = immediateBytes / count
		local retainedPerObject = retainedBytes / count
		local temporaryPerObject = temporaryBytes / count
		local releasedPerObject = releasedBytes / count
		local buildUsPerObject = buildSeconds * 1_000_000 / count
		local buildObjectsPerSecond = count / math.max(buildSeconds, 1e-12)

		immediateValues[#immediateValues + 1] = immediatePerObject
		retainedValues[#retainedValues + 1] = retainedPerObject
		temporaryValues[#temporaryValues + 1] = temporaryPerObject
		releasedValues[#releasedValues + 1] = releasedPerObject
		buildValues[#buildValues + 1] = buildUsPerObject
		throughputValues[#throughputValues + 1] = buildObjectsPerSecond
		baselineNoiseValues[#baselineNoiseValues + 1] = baselineNoiseBytes
		retainedNoiseValues[#retainedNoiseValues + 1] = retainedNoiseBytes
		releaseNoiseValues[#releaseNoiseValues + 1] = releaseNoiseBytes

		roundResults[#roundResults + 1] = {
			Round = round,

			ImmediateBytes = immediateBytes,
			RetainedBytes = retainedBytes,
			TemporaryBytes = temporaryBytes,
			ReleasedBytes = releasedBytes,

			ImmediateBytesPerObject = immediatePerObject,
			RetainedBytesPerObject = retainedPerObject,
			TemporaryBytesPerObject = temporaryPerObject,
			ReleasedBytesPerObject = releasedPerObject,

			BuildMicrosecondsPerObject = buildUsPerObject,
			BuildObjectsPerSecond = buildObjectsPerSecond,
			LogicalBytes = logicalBytes,

			BaselineNoiseBytes = baselineNoiseBytes,
			RetainedNoiseBytes = retainedNoiseBytes,
			ReleaseNoiseBytes = releaseNoiseBytes,
		}
	end

	local retainedSummary = summarize(retainedValues)
	local retainedToLogicalRatio: number? = nil

	if representativeLogicalBytes ~= nil and representativeLogicalBytes > 0 then
		retainedToLogicalRatio = retainedSummary.Median / representativeLogicalBytes
	end

	local result: Result = {
		Name = name,
		Count = count,
		Rounds = rounds,

		Immediate = summarize(immediateValues),
		Retained = retainedSummary,
		Temporary = summarize(temporaryValues),
		Released = summarize(releasedValues),
		BuildMicroseconds = summarize(buildValues),
		BuildObjectsPerSecond = summarize(throughputValues),

		BaselineNoiseBytes = summarize(baselineNoiseValues),
		RetainedNoiseBytes = summarize(retainedNoiseValues),
		ReleaseNoiseBytes = summarize(releaseNoiseValues),

		LogicalBytes = representativeLogicalBytes,
		RetainedToLogicalRatio = retainedToLogicalRatio,
		RoundResults = roundResults,
	}

	if shouldPrint then
		MemoryTest.PrintResult(result)
	end

	return result
end

function MemoryTest.Compare(results: {Result}): {Result}
	assert(#results > 0, "MemoryTest.Compare: results cannot be empty")

	local sorted = table.clone(results)

	table.sort(sorted, function(a, b)
		if a.Retained.Median == b.Retained.Median then
			return a.BuildMicroseconds.Median < b.BuildMicroseconds.Median
		end

		return a.Retained.Median < b.Retained.Median
	end)

	print("")
	print("========================================================================================================")
	print("MemoryTest v" .. VERSION .. " - RETAINED LUAU HEAP COMPARISON")
	print("========================================================================================================")
	print(string.format(
		"%-28s %14s %14s %14s %13s %14s",
		"Test",
		"Retained",
		"Immediate",
		"Temporary",
		"Build us",
		"Throughput"
		))

	for _, result in ipairs(sorted) do
		print(string.format(
			"%-28s %14s %14s %14s %13.3f %14s",
			result.Name,
			MemoryTest.FormatBytes(result.Retained.Median),
			MemoryTest.FormatBytes(result.Immediate.Median),
			MemoryTest.FormatBytes(result.Temporary.Median),
			result.BuildMicroseconds.Median,
			MemoryTest.FormatRate(result.BuildObjectsPerSecond.Median)
			))
	end

	print("--------------------------------------------------------------------------------------------------------")

	local winner = sorted[1]

	print(
		"Lowest retained heap:",
		winner.Name,
		MemoryTest.FormatBytes(winner.Retained.Median)
	)

	for index = 2, #sorted do
		local result = sorted[index]

		if winner.Retained.Median > 0 then
			local multiplier = result.Retained.Median / winner.Retained.Median
			local extraPercent = (multiplier - 1) * 100

			print(string.format(
				"%s uses %.2fx the retained heap of %s (+%.2f%%)",
				result.Name,
				multiplier,
				winner.Name,
				extraPercent
				))
		elseif result.Retained.Median > 0 then
			print(string.format(
				"%s retains %s while %s measured 0 B",
				result.Name,
				MemoryTest.FormatBytes(result.Retained.Median),
				winner.Name
				))
		end
	end

	print("========================================================================================================")

	return sorted
end

function MemoryTest.Version(): string
	return VERSION
end

return MemoryTest
