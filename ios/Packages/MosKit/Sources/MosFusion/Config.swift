import Foundation

/// Every threshold of docs/SPEC.md chapter 6. These are physically motivated start values;
/// tune them here after the first field test.
public struct FusionConfig: Sendable {
    public var g = 9.81
    public var sampleRate = 104.0

    // Calibration
    public var stillGyro = 3.0            // deg/s
    public var stillAccel = 0.03          // g
    public var stillSeconds = 1.5
    public var axisSamples = 500
    public var axisRatio = 4.0            // lambda1 / lambda2
    public var axisMinSpeed = 3.0         // m/s
    public var refineAlpha = 0.02
    public var slipAngle = 10.0           // deg
    /// After so many s without samples the sensor may have been taken off and attached again.
    public var remountGap = 10.0
    /// deg between the stored and the measured vertical while standing, up to which a stored mounting counts as unchanged.
    /// The same as `mountDoubtAngle`, not checked with real boots. Standing on a slope can exceed it, then the check waits.
    public var mountCheckAngle = 8.0
    public var maxGyroBias = 20.0         // deg/s, the same limit as in the firmware
    /// deg/s by which the orientation may turn during a window that is taken for standing still. The orientation already
    /// has the offset of the firmware removed, so a turn that shows here is real and not an error of the gyroscope.
    public var stillTurnRate = 1.0
    public var slipTurns = 3              // consecutive turns that must agree before the mounting is dropped

    public var mountDoubtAngle = 8.0      // deg, constant difference between the boots in turns to both sides
    public var mountDoubtTurns = 3        // turns to each side before that is judged

    // Turn segmentation
    public var hysteresis = 5.0           // deg
    public var minTurn = 0.6              // s
    public var maxTurn = 6.0
    public var edgeDwell = 0.06           // s beyond the hysteresis before an edge change counts
    public var maxRoll = 90.0             // deg, beyond this the boot lies on its side or upside down: a fall
    public var maxPitch = 75.0            // deg, near 90 the roll angle is undefined

    /// Share of a turn that may be missing or interpolated. One lost packet in the shortest turn is just below it.
    public var maxMissing = 0.1

    // Metrics
    public var aFrameDiff = 8.0           // deg
    public var aFrameShare = 0.4
    public var aFrameMinEdge = 15.0
    public var backseatAngle = -3.0       // deg
    public var forwardImpulse = -0.05     // m/s
    public var gLowPass = 5.0             // Hz
    /// The pitch formula of the spec compares with the pitch while standing on flat ground. On a
    /// slope the whole ski tilts forward, which can hide a backseat position. Set to true to
    /// subtract the slope along the direction of travel. Off by default = formula as specified.
    public var compensatePitchForSlope = false

    // Slope
    public var slopeWindow = 100.0        // m along the piste
    public var slopeMinSpeed = 2.0        // m/s
    public var pisteMaxDistance = 40.0    // m

    // Jump
    public var freefallG = 0.3
    public var landingG = 2.0
    public var minAirTime = 0.15
    public var landingWindow = 0.3
    /// s between two samples. Five are missing then, and a flight that nobody measured is no flight.
    public var jumpMaxGap = 0.05
    /// s. A sensor that shows no force for longer is broken: nobody falls for three seconds on skis.
    public var maxAirTime = 3.0

    // Index
    public var minScoredTurns = 8
    public var maxTurnGap = 3.0           // s without a valid turn ends a scored segment
    public var roughGStd = 0.45           // g, "Buckel/Tiefschnee"
    public var roughSpeed = 6.0           // m/s

    // Lift automaton
    public var liftClimb = 0.5            // m/s
    public var liftClimbSeconds = 30.0
    public var liftLineDistance = 30.0    // m
    public var liftCourse = 25.0          // deg
    public var runSink = -0.3             // m/s
    public var runSpeed = 2.5             // m/s
    public var pauseSpeed = 1.0
    public var pauseSeconds = 20.0
    public var stateHold = 10.0           // s
    public var maxPlausibleSpeed = 150 / 3.6
    /// s after the measurement. GPS measures once a second, so this allows two missing values. In 3 s a skier can brake
    /// from 60 km/h to a stop or get that fast. The app also refuses positions that are older than 3 s.
    public var speedAge = 3.0
    // Without a known speed only a clear descent with turns is a run. Stairs and walking stay below 1 m/s.
    public var blindSink = -1.0           // m/s
    public var blindEdgeChanges = 3       // in 10 s
    /// Without a known speed a run also ends when the height has not changed for a while: after this many s if the boots
    /// do not move or send nothing. A traverse without a turn lasts less, and it still sinks.
    public var quietSeconds = 60.0
    /// The same if the boots move. Steps in a hut look like turns, but nobody makes turns on the level for so long.
    public var levelSeconds = 180.0
    public var quietClimb = 0.2           // m/s, up or down
    /// m below the place of the last stop. Until then a skier whose speed gets lost while standing counts as still there.
    public var leftStop = 5.0

    public var bootGap = 1.0              // s without boot data that make a run incomplete
    public var minDescent = 30.0          // m, a run without turns must be at least this high
    public var glideSeconds = 10.0        // s of fast sinking start a run even without turns

    // iPhone in the thigh pocket
    public var phoneLowPass = 1.0         // Hz
    public var phoneSpeedAge = 10.0       // s, an older GPS speed does not count any more
    public var phoneSwing = 20.0          // deg/s, rotation that counts as a swing in the sensor check

    public init() {}
}
