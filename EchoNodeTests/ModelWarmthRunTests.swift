#if DEBUG
    @testable import EchoNode
    import Testing

    @MainActor struct ModelWarmthRunTests {
        @Test func refusesLiveAndUnbundledProcesses() {
            for identifier in [nil, "com.jmpijll.EchoNode", "another.bundle"] {
                #expect(throws: ModelWarmthRun.Failure.self) {
                    try ModelWarmthRun.Configuration.parse([], bundleID: identifier)
                }
            }
        }

        @Test func defaultCurveHasEveryRequestedIdleAgeAndNoSpeculativeActivity() throws {
            let value = try ModelWarmthRun.Configuration.parse([], bundleID: ModelWarmthRun.bundleID)
            #expect(value.gaps == [30, 60, 120, 300, 600])
            #expect(value.cadence == 0)
            #expect(value.speakingLead == 0)
            #expect(!value.prewarmRecording)
            #expect(value.activeSeconds == 0)
            #expect(value.launchLead == nil)
            #expect(!value.command)
            #expect(!value.keepPolishReady)
        }

        @Test func phasePlanInterleavesThreeOfEveryOffsetAndUncensoredWindows() {
            let blocks = ModelWarmthPhaseRun.plan
            #expect(blocks.count == 3)
            #expect(blocks.allSatisfy { Set($0) == [2, 5, 10, 20, 30, 40, 60] })
            for offset in [2, 5, 10, 20, 30, 40] {
                #expect(blocks.flatMap(\.self).filter { $0 == offset }.count == 3)
            }
            #expect(blocks[0] != blocks[1] && blocks[1] != blocks[2])
        }

        @Test func phaseResumeIsBoundedToThePlan() throws {
            #expect(try ModelWarmthPhaseRun.startIndex([]) == 0)
            #expect(try ModelWarmthPhaseRun.startIndex(["--phase-start=20"]) == 20)
            for value in ["-1", "21", "nan", "2.5"] {
                #expect(throws: ModelWarmthPhaseRun.Failure.self) {
                    try ModelWarmthPhaseRun.startIndex(["--phase-start=\(value)"])
                }
            }
        }

        @Test func phaseRetriesSelectMissingCellsWithoutReplayingCompletedOnes() throws {
            #expect(try ModelWarmthPhaseRun.retryOffsets([]) == nil)
            #expect(try ModelWarmthPhaseRun.retryOffsets(["--phase-retry=2,20"]) == [2, 20])
            #expect(try ModelWarmthPhaseRun.retryOffsets(["--phase-retry=5,5,5"]) == [5, 5, 5])
            for value in ["", "3", "2,", "nan"] {
                #expect(throws: ModelWarmthPhaseRun.Failure.self) {
                    try ModelWarmthPhaseRun.retryOffsets(["--phase-retry=\(value)"])
                }
            }
            #expect(throws: ModelWarmthPhaseRun.Failure.self) {
                try ModelWarmthPhaseRun.retryOffsets(["--phase-retry=2", "--phase-start=1"])
            }
        }

        @Test func phaseConditioningIsBoundedWithinTheActivityWindow() throws {
            #expect(try ModelWarmthPhaseRun.refreshCount([]) == 1)
            #expect(try ModelWarmthPhaseRun.refreshCount(["--phase-refreshes=3"]) == 3)
            for value in ["0", "11", "nan", "2.5"] {
                #expect(throws: ModelWarmthPhaseRun.Failure.self) {
                    try ModelWarmthPhaseRun.refreshCount(["--phase-refreshes=\(value)"])
                }
            }
        }

        @Test func productionOptInUsesExplicitProbeFlag() throws {
            let value = try ModelWarmthRun.Configuration.parse(["--keep-polish-ready"], bundleID: ModelWarmthRun.bundleID)
            #expect(value.keepPolishReady)
        }

        @Test(arguments: ["--command", "--reuse-hint", "--cadence=45", "--active-seconds=900", "--trigger-lead=3", "--launch-lead=3"])
        func productionPolicyRejectsCompetingExperiments(argument: String) {
            #expect(throws: ModelWarmthRun.Failure.self) {
                try ModelWarmthRun.Configuration.parse(["--keep-polish-ready", argument], bundleID: ModelWarmthRun.bundleID)
            }
        }

        @Test func readsBoundedActivityAndCommandTriggerControls() throws {
            let value = try ModelWarmthRun.Configuration.parse(
                [
                    "--command",
                    "--reuse-hint",
                    "--speaking-lead=3",
                    "--prewarm-recording",
                    "--alternate-prewarm",
                    "--gaps=120,300",
                    "--cadence=20",
                    "--active-seconds=180",
                    "--trigger-lead=10",
                    "--launch-lead=10"
                ],
                bundleID: ModelWarmthRun.bundleID
            )
            #expect(value.command)
            #expect(value.reuseHint)
            #expect(value.speakingLead == 3)
            #expect(value.prewarmRecording)
            #expect(value.alternatePrewarm)
            #expect(value.gaps == [120, 300])
            #expect(value.cadence == 20)
            #expect(value.activeSeconds == 180)
            #expect(value.triggerLead == 10)
            #expect(value.launchLead == 10)
            let implicitLead = try ModelWarmthRun.Configuration.parse(["--prewarm-recording"], bundleID: ModelWarmthRun.bundleID)
            #expect(implicitLead.speakingLead == 3)
        }

        @Test(arguments: [
            "--gaps=",
            "--gaps=30,,60",
            "--gaps=-1",
            "--gaps=nan",
            "--gaps=1801",
            "--cadence=nan",
            "--active-seconds=-1",
            "--trigger-lead=inf",
            "--speaking-lead=nan"
        ])
        func rejectsInvalidStudyDurations(argument: String) {
            #expect(throws: ModelWarmthRun.Failure.self) {
                try ModelWarmthRun.Configuration.parse([argument], bundleID: ModelWarmthRun.bundleID)
            }
        }
    }
#endif
