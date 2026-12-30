import XCTest
@testable import PulseCore

final class CoreLoadTests: XCTestCase {
    func testSplitsUserAndSystem() {
        let before = CoreTicks(user: 100, system: 50, idle: 850, nice: 0)
        let after = CoreTicks(user: 160, system: 70, idle: 870, nice: 0)
        let load = CoreLoad.between(before, after)
        XCTAssertEqual(load.user, 0.6, accuracy: 1e-9)
        XCTAssertEqual(load.system, 0.2, accuracy: 1e-9)
        XCTAssertEqual(load.total, 0.8, accuracy: 1e-9)
    }

    func testNoTicksMeansIdle() {
        let ticks = CoreTicks(user: 5, system: 5, idle: 5, nice: 5)
        XCTAssertEqual(CoreLoad.between(ticks, ticks), .idle)
    }

    func testCounterWraparound() {
        let before = CoreTicks(user: UInt32.max - 9, system: 0, idle: 0, nice: 0)
        let after = CoreTicks(user: 10, system: 0, idle: 20, nice: 0)
        let load = CoreLoad.between(before, after)
        XCTAssertEqual(load.user, 0.5, accuracy: 1e-9)
    }

    func testAverage() {
        let cores = [CoreLoad(user: 1, system: 0), CoreLoad(user: 0.25, system: 0.25)]
        XCTAssertEqual(CoreLoad.average(cores), 0.75, accuracy: 1e-9)
        XCTAssertEqual(CoreLoad.average([]), 0)
    }
}

final class AppGroupingTests: XCTestCase {
    func testHelperBelongsToOutermostApp() {
        let path = "/Applications/OrbStack.app/Contents/Frameworks/OrbStack Helper.app/Contents/MacOS/OrbStack Helper"
        let identity = AppGrouping.identity(path: path, pid: 1)
        XCTAssertEqual(identity.name, "OrbStack")
        XCTAssertEqual(identity.id, "/Applications/OrbStack.app")
        XCTAssertEqual(identity.iconPath, "/Applications/OrbStack.app")
    }

    func testPlainExecutable() {
        let identity = AppGrouping.identity(path: "/usr/libexec/mds_stores", pid: 1)
        XCTAssertEqual(identity.name, "mds_stores")
        XCTAssertEqual(identity.id, "/usr/libexec/mds_stores")
    }

    func testNameOnlyAndEmptyPath() {
        XCTAssertEqual(AppGrouping.identity(path: "kernel_task", pid: 0).name, "kernel_task")
        XCTAssertEqual(AppGrouping.identity(path: "", pid: 42).name, "pid 42")
    }

    func testExecutableNamedLikeBundleIsNotABundle() {
        let identity = AppGrouping.identity(path: "/opt/tools/runner.app", pid: 1)
        XCTAssertEqual(identity.name, "runner.app")
    }

    func testSumsAndRanks() {
        var processes = [
            ProcessReading(pid: 1, path: "/Applications/A.app/Contents/MacOS/A", cpuPercent: 40, memoryBytes: 100),
            ProcessReading(pid: 2, path: "/Applications/A.app/Contents/Helpers/H", cpuPercent: 30, memoryBytes: 50),
            ProcessReading(pid: 3, path: "/usr/bin/b", cpuPercent: 60, memoryBytes: 500),
        ]
        for index in 0..<10 {
            processes.append(ProcessReading(
                pid: Int32(100 + index), path: "/usr/bin/small\(index)", cpuPercent: 1, memoryBytes: 1
            ))
        }
        let snapshot = AppGrouping.snapshot(of: processes)
        XCTAssertEqual(snapshot.processCount, 13)
        XCTAssertEqual(snapshot.topByCPU.count, AppGrouping.topCount)
        XCTAssertEqual(snapshot.topByCPU[0].name, "A")
        XCTAssertEqual(snapshot.topByCPU[0].cpuPercent, 70, accuracy: 1e-9)
        XCTAssertEqual(snapshot.topByCPU[0].processCount, 2)
        XCTAssertEqual(snapshot.topByCPU[1].name, "b")
        XCTAssertEqual(snapshot.topByMemory[0].name, "b")
        XCTAssertEqual(snapshot.topByMemory[1].memoryBytes, 150)
    }
}

final class ProcessMathTests: XCTestCase {
    func testPercentOfOneCore() {
        let percent = ProcessMath.cpuPercent(previousNs: 1_000, currentNs: 3_001_000, elapsedNs: 1_000_000)
        XCTAssertEqual(percent, 300, accuracy: 1e-9)
    }

    func testReusedPidOrNoElapsedTimeGivesZero() {
        XCTAssertEqual(ProcessMath.cpuPercent(previousNs: 500, currentNs: 100, elapsedNs: 1_000), 0)
        XCTAssertEqual(ProcessMath.cpuPercent(previousNs: 0, currentNs: 100, elapsedNs: 0), 0)
    }

    func testParsesPSOutput() {
        let text = """
            1   0.3  21344
          412 102.5 450000
        garbage line
           77   abc  10
        """
        let entries = PSOutput.parse(text)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[412], PSEntry(cpuPercent: 102.5, memoryBytes: 450_000 * 1024))
        XCTAssertEqual(entries[1]?.cpuPercent, 0.3)
    }
}

final class FormattingTests: XCTestCase {
    func testBytes() {
        XCTAssertEqual(Formatting.bytes(450 * 1024 * 1024), "450 MB")
        XCTAssertEqual(Formatting.bytes(UInt64(35.1 * 1024 * 1024 * 1024)), "35.1 GB")
    }

    func testPercentIsClamped() {
        XCTAssertEqual(Formatting.percent(0.566), "57%")
        XCTAssertEqual(Formatting.percent(1.4), "100%")
        XCTAssertEqual(Formatting.percent(-1), "0%")
    }

    func testUptime() {
        XCTAssertEqual(Formatting.uptime(17 * 60 + 8), "00:17:08")
        XCTAssertEqual(Formatting.uptime(3 * 86_400 + 4 * 3600 + 5), "3d 04:00:05")
    }
}

final class KeepAwakeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    func testChoiceToMode() {
        XCTAssertEqual(KeepAwakeChoice.off.mode(from: now), .off)
        XCTAssertEqual(KeepAwakeChoice.forever.mode(from: now), .forever)
        XCTAssertEqual(KeepAwakeChoice.oneHour.mode(from: now), .until(now.addingTimeInterval(3600)))
    }

    func testActiveAndRemaining() {
        let mode = KeepAwakeMode.until(now.addingTimeInterval(90))
        XCTAssertTrue(mode.isActive(at: now))
        XCTAssertEqual(mode.remaining(at: now), 90)
        XCTAssertFalse(mode.isActive(at: now.addingTimeInterval(90)))
        XCTAssertNil(mode.remaining(at: now.addingTimeInterval(91)))
        XCTAssertTrue(KeepAwakeMode.forever.isActive(at: now))
        XCTAssertNil(KeepAwakeMode.forever.remaining(at: now))
        XCTAssertFalse(KeepAwakeMode.off.isActive(at: now))
    }

    func testRestore() {
        let saved = KeepAwakeState(choice: .twoHours, from: now)
        let later = now.addingTimeInterval(600)
        XCTAssertEqual(
            KeepAwakeState.restore(choiceRaw: saved.choice.rawValue, deadline: saved.storedDeadline, now: later),
            saved
        )
        let afterDeadline = now.addingTimeInterval(7201)
        XCTAssertEqual(
            KeepAwakeState.restore(choiceRaw: saved.choice.rawValue, deadline: saved.storedDeadline, now: afterDeadline),
            .off
        )
        XCTAssertEqual(
            KeepAwakeState.restore(choiceRaw: KeepAwakeChoice.forever.rawValue, deadline: 0, now: now).mode,
            .forever
        )
        XCTAssertEqual(KeepAwakeState.restore(choiceRaw: 12345, deadline: 0, now: now), .off)
    }

    func testRequiredAssertions() {
        XCTAssertEqual(KeepAwakeAssertion.required(allowDisplaySleep: false), [.systemSleep, .displaySleep])
        XCTAssertEqual(KeepAwakeAssertion.required(allowDisplaySleep: true), [.systemSleep])
    }
}

final class TemperatureTests: XCTestCase {
    func testFloatValueIsLittleEndian() {
        let bytes = withUnsafeBytes(of: Float32(61.25).bitPattern.littleEndian) { Array($0) }
        XCTAssertEqual(SMCValue(type: "flt ", bytes: bytes).celsius, 61.25)
    }

    func testFixedPointValueIsBigEndian() {
        XCTAssertEqual(SMCValue(type: "sp78", bytes: [0x3D, 0x80]).celsius, 61.5)
        XCTAssertEqual(SMCValue(type: "sp78", bytes: [0xFF, 0x00]).celsius, -1)
    }

    func testOtherTypesAndSizesAreNotTemperatures() {
        XCTAssertNil(SMCValue(type: "ui8 ", bytes: [61]).celsius)
        XCTAssertNil(SMCValue(type: "flt ", bytes: [0, 0]).celsius)
        XCTAssertNil(SMCValue(type: "sp78", bytes: [0x3D]).celsius)
        let notANumber = withUnsafeBytes(of: Float32.nan.bitPattern.littleEndian) { Array($0) }
        XCTAssertNil(SMCValue(type: "flt ", bytes: notANumber).celsius)
    }

    func testKeyNamesPackToFourBytes() {
        XCTAssertEqual(SMCCode.pack("Tp01"), 0x5470_3031)
        XCTAssertEqual(SMCCode.unpack(0x5470_3031), "Tp01")
        XCTAssertNil(SMCCode.pack("Tp0"))
        XCTAssertNil(SMCCode.pack("Tp°"))
    }

    func testChipGeneration() {
        XCTAssertEqual(CPUSensors.generation(chip: "Apple M2 Max"), "M2")
        XCTAssertEqual(CPUSensors.generation(chip: "Apple M4"), "M4")
        XCTAssertEqual(CPUSensors.generation(chip: "Apple A18 Pro"), "A18")
        XCTAssertNil(CPUSensors.generation(chip: "Intel(R) Core(TM) i9-9980HK CPU @ 2.40GHz"))
    }

    func testKnownKeysByGeneration() {
        XCTAssertEqual(CPUSensors.knownKeys(chip: "Apple M1 Pro")?.contains("Tp0T"), true)
        XCTAssertEqual(CPUSensors.knownKeys(chip: "Apple M3 Max")?.contains("Tf04"), true)
        XCTAssertNil(CPUSensors.knownKeys(chip: "Apple M99"))
        XCTAssertNil(CPUSensors.knownKeys(chip: "Intel(R) Core(TM) i7-8750H CPU @ 2.20GHz"))
    }

    func testFallbackRuleForUnlistedChips() {
        let apple = "Apple M99"
        XCTAssertTrue(CPUSensors.looksLikeCPUKey("Tp0A", chip: apple))
        XCTAssertTrue(CPUSensors.looksLikeCPUKey("Te05", chip: apple))
        XCTAssertFalse(CPUSensors.looksLikeCPUKey("Tg05", chip: apple))
        XCTAssertFalse(CPUSensors.looksLikeCPUKey("TC0D", chip: apple))

        let intel = "Intel(R) Core(TM) i9-9980HK CPU @ 2.40GHz"
        XCTAssertTrue(CPUSensors.looksLikeCPUKey("TC0D", chip: intel))
        XCTAssertTrue(CPUSensors.looksLikeCPUKey("TC3C", chip: intel))
        XCTAssertFalse(CPUSensors.looksLikeCPUKey("TC0P", chip: intel))
        XCTAssertFalse(CPUSensors.looksLikeCPUKey("TCGC", chip: intel))
        XCTAssertFalse(CPUSensors.looksLikeCPUKey("Tp01", chip: intel))
    }

    func testKeySelection() {
        let available = ["Tp01", "Tp02", "Tp1h", "Te04", "Te05", "Tg05", "Tf04", "TC0D", "#KEY"]
        XCTAssertEqual(CPUSensors.keys(among: available, chip: "Apple M2 Max"), ["Tp01", "Tp1h", "Te04", "Te05"])
        XCTAssertEqual(CPUSensors.keys(among: available, chip: "Apple M3"), ["Te04", "Te05", "Tf04"])
        XCTAssertEqual(CPUSensors.keys(among: available, chip: "Apple M99"), ["Tp01", "Tp02", "Tp1h", "Te04", "Te05"])
        XCTAssertEqual(CPUSensors.keys(among: available, chip: "Intel(R) Core(TM) i7"), ["TC0D"])
    }

    func testReadingIsHeldThroughShortGaps() {
        let start = Date(timeIntervalSince1970: 1_000)
        var held = HeldReading()
        XCTAssertNil(held.update(nil, at: start))
        XCTAssertEqual(held.update(61, at: start), 61)
        XCTAssertEqual(held.update(nil, at: start.addingTimeInterval(HeldReading.holdInterval)), 61)
        XCTAssertNil(held.update(nil, at: start.addingTimeInterval(HeldReading.holdInterval + 1)))
        XCTAssertNil(held.update(nil, at: start.addingTimeInterval(2)))
        XCTAssertEqual(held.update(58, at: start.addingTimeInterval(HeldReading.holdInterval + 2)), 58)
    }

    func testHottestSkipsDeadSensors() {
        XCTAssertEqual(CPUSensors.hottest([0, 6.7, 58.4, 69.3, 61.0]), 69.3)
        XCTAssertEqual(CPUSensors.hottest([55, 250]), 55)
        XCTAssertNil(CPUSensors.hottest([0, 4.6, -7.1]))
        XCTAssertNil(CPUSensors.hottest([]))
    }

    func testTemperatureFormatting() {
        XCTAssertEqual(Formatting.temperature(celsius: 53.6, scale: .celsius), "54°C")
        XCTAssertEqual(Formatting.temperature(celsius: 53.6, scale: .celsius, compact: true), "54°")
        XCTAssertEqual(Formatting.temperature(celsius: 100, scale: .fahrenheit), "212°F")
        XCTAssertEqual(Formatting.temperature(celsius: 54, scale: .fahrenheit, compact: true), "129°")
    }
}

final class LiveSamplerTests: XCTestCase {
    func testTemperatureSamplerReadsThisMachine() throws {
        let sampler: TemperatureSampler
        do {
            sampler = try TemperatureSampler()
        } catch SamplerError.sensorsUnavailable {
            throw XCTSkip("This machine has no readable CPU temperature sensors")
        }
        let reading = try XCTUnwrap(try sampler.sample())
        XCTAssertTrue(CPUSensors.validCelsius.contains(reading), "\(reading)")
    }

    func testControllerListsKeysAndReportsMissingOnes() throws {
        let controller: SMCConnection
        do {
            controller = try SMCConnection()
        } catch SamplerError.sensorsUnavailable {
            throw XCTSkip("This machine has no sensor controller")
        }
        XCTAssertGreaterThan(try controller.allKeys().count, 100)
        XCTAssertNil(try controller.read("Zz9!"))
        XCTAssertThrowsError(try controller.read("toolong"))
    }

    func testSystemSamplerReadsThisMachine() throws {
        let sampler = SystemSampler()
        _ = try sampler.sample()
        let info = try sampler.sample()
        XCTAssertEqual(info.cores.count, ProcessInfo.processInfo.processorCount)
        XCTAssertGreaterThan(info.memory.usedBytes, 0)
        XCTAssertLessThanOrEqual(info.memory.usedBytes, info.memory.totalBytes)
        XCTAssertEqual(info.loadAverage.count, 3)
        XCTAssertGreaterThan(info.uptime, 0)
    }

    func testProcessSamplerSeesSystemAndOwnProcesses() throws {
        let sampler = ProcessSampler()
        try sampler.prime()
        var spin = 0.0
        for index in 0..<20_000_000 { spin += Double(index).squareRoot() }
        XCTAssertGreaterThan(spin, 0)
        let snapshot = try sampler.sample()
        XCTAssertGreaterThan(snapshot.processCount, 50)
        XCTAssertEqual(snapshot.topByCPU.count, AppGrouping.topCount)
        XCTAssertGreaterThan(snapshot.topByCPU[0].cpuPercent, 0)
        XCTAssertGreaterThan(snapshot.topByMemory[0].memoryBytes, 0)
    }
}
