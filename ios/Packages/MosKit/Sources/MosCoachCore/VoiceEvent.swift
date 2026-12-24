/// Everything the app may announce. Clips, phases and cooldowns of each event are in Voice/triggers.json.
public enum VoiceEvent: String, CaseIterable, Codable, Sendable {
    // corrections while skiing
    case rideEdge = "ride.edge", rideTransition = "ride.transition", ridePair = "ride.pair"
    case rideStance = "ride.stance", rideRhythm = "ride.rhythm", rideLeftStart = "ride.leftStart"
    // only after a measured improvement
    case praiseEdge = "praise.edge", praiseTransition = "praise.transition", praisePair = "praise.pair"
    case praiseStance = "praise.stance", praiseRhythm = "praise.rhythm", praiseLeftStart = "praise.leftStart"
    case beatFound = "beat.found", beatReady = "beat.ready"
    case challengeHalfway = "challenge.halfway", challengeTenSeconds = "challenge.tenSeconds"
    case challengeReady = "challenge.ready"
    case greetingMorning = "greeting.morning", greetingMidday = "greeting.midday"
    case greetingAfternoon = "greeting.afternoon"
    case sessionFirstRun = "session.firstRun", sessionResumed = "session.resumed", sessionSaved = "session.saved"
    case sessionQuieterRun = "session.quieterRun"
    case calibrationPlace = "calibration.place", calibrationStart = "calibration.start"
    case calibrationDone = "calibration.done"
    case sidesCheck = "sides.check", sidesMismatch = "sides.mismatch"
    case sensorBothReady = "sensor.bothReady", sensorLeftMissing = "sensor.leftMissing"
    case sensorRightMissing = "sensor.rightMissing", sensorShifted = "sensor.shifted"
    case sensorLeftBatteryLow = "sensor.leftBatteryLow"
    case modeRestart = "mode.restart", modeFree = "mode.free"
    case drillSelected = "drill.selected", drillHits5 = "drill.hits5", drillHits10 = "drill.hits10"
    case drillHits15 = "drill.hits15"
    case levelUp = "level.up"
    case goalReached = "goal.reached", goalOpen = "goal.open"
    case liftStarted = "lift.started"
    case runSaved = "run.saved", runBaseline = "run.baseline"
    case reviewAvailable = "review.available", reviewRequested = "review.requested", reviewRest = "review.rest"
    case debriefShortRhythm = "debrief.shortRhythm", debriefEdgeGap = "debrief.edgeGap"
    case debriefSwitchLag = "debrief.switchLag", debriefRhythm = "debrief.rhythm"
    // one idea for the next run
    case nextSwitch = "next.switch", nextBalance = "next.balance", nextEdging = "next.edging"
    case nextRotary = "next.rotary", nextRhythm = "next.rhythm", nextKeep = "next.keep", nextDrill = "next.drill"
    case nextWithoutBeat = "next.withoutBeat"
    // what the measurement cannot give
    case dataTooFewTurns = "data.tooFewTurns", dataBaseline = "data.baseline"
    case dataFirstReference = "data.firstReference", dataClock = "data.clock", dataMount = "data.mount"
    case dataGap = "data.gap", dataOrientation = "data.orientation", dataPosition = "data.position"
    case dataContext = "data.context", dataOnePair = "data.onePair", dataNoComparison = "data.noComparison"
    // explicit questions
    case askWeight = "ask.weight", askBootRoll = "ask.bootRoll", askGrip = "ask.grip", askFlatSki = "ask.flatSki"
    case askAFrame = "ask.aFrame", askGyro = "ask.gyro", askWedge = "ask.wedge", askPitch = "ask.pitch"
    case askBackseat = "ask.backseat", askCarve = "ask.carve", askSkid = "ask.skid", askMixedTurn = "ask.mixedTurn"
    case askUpperBody = "ask.upperBody", askBodyCentre = "ask.bodyCentre", askAnkle = "ask.ankle"
    case askBodySymmetry = "ask.bodySymmetry", askSpeedVsRhythm = "ask.speedVsRhythm", askStyle = "ask.style"
    case askBiggerAngle = "ask.biggerAngle", askOffline = "ask.offline", askSilent = "ask.silent"
    case askNoScore = "ask.noScore", askDataGap = "ask.dataGap", askScore = "ask.score", askAccuracy = "ask.accuracy"
    case askCompared = "ask.compared", askMute = "ask.mute", askGForce = "ask.gForce", askRotary = "ask.rotary"
    case askRhythm = "ask.rhythm", askUnclear = "ask.unclear"
    // what the skier says about snow or body
    case reportIce = "report.ice", reportFirm = "report.firm", reportSlush = "report.slush"
    case reportPowder = "report.powder", reportSoft = "report.soft", reportMixed = "report.mixed"
    case reportSteep = "report.steep", reportCrowded = "report.crowded", reportEasy = "report.easy"
    case reportFresh = "report.fresh", reportTired = "report.tired", reportPain = "report.pain"
    case reportCold = "report.cold"
    // short sounds, never while skiing
    case soundCalibrationStart = "sound.calibrationStart", soundCalibrationDone = "sound.calibrationDone"
    case soundSensorConnected = "sound.sensorConnected", soundBothConnected = "sound.bothConnected"
    case soundSensorMissing = "sound.sensorMissing", soundSensorBack = "sound.sensorBack"
    case soundBatteryLow = "sound.batteryLow", soundSessionStart = "sound.sessionStart"
    case soundSessionEnd = "sound.sessionEnd", soundRunSaved = "sound.runSaved", soundLevelUp = "sound.levelUp"
    case soundRecord = "sound.record", soundBadge = "sound.badge", soundDrillStart = "sound.drillStart"
    case soundListenStart = "sound.listenStart", soundListenEnd = "sound.listenEnd"
    case soundNotUnderstood = "sound.notUnderstood", soundRecordingError = "sound.recordingError"

    /// A correction or an idea for the next run. Only that belongs to "Today's Tips", no praise, status, number or answer.
    public var isAdvice: Bool { rawValue.hasPrefix("ride.") || rawValue.hasPrefix("next.") || self == .debriefRhythm }
}
