#if DEBUG
    extension CommandModeCoordinator {
        /// Lets the screenshot run show a status line without running a command.
        func showOutcomeForScreenshot(_ outcome: CommandOutcome) {
            setOutcome(outcome)
        }
    }
#endif
