/// Changes of the app that the rider can see, newest first. Only what is really in this build belongs here.
public struct WhatsNew: Equatable, Sendable {
    /// Higher for every later entry. The app remembers the highest one the rider has seen.
    public let number: Int
    public let title: String
    public let lines: [String]

    public static let entries = [
        WhatsNew(number: 4, title: "Less repetition from the coach", lines: [
            "After a run the voice no longer repeats your strongest area if it is the same as before. The screen still shows it.",
            "The same advice twice in a row now comes in other words.",
            "If your left and right turns were clearly different, the coach says so after a good run.",
            "With the studio voice, the first review of a session begins with your first name."
        ]),
        WhatsNew(number: 3, title: "Turn details", lines: [
            "Snowplow turns have their own line under Turn types. It is a suspicion from your boots and gets no score.",
            "Edge build: how much of your highest boot angle you keep through the middle of a turn.",
            "Boot turn angle and distance for each turn. All three are estimates without a goal or a part in your score."
        ]),
        WhatsNew(number: 2, title: "A coach in German", lines: [
            "Choose a German iOS voice under Coach voices, and the coach speaks and listens in German. The studio recordings stay English.",
            "A chosen iOS voice also uses your first name at the end of the day, and it needs no private recordings."
        ]),
        WhatsNew(number: 1, title: "Maps and history", lines: [
            "Where you skied: all recorded tracks on one map.",
            "Import GPX files and see them on that map. They never count as your runs.",
            "Bookmark runs and filter the list by bookmarks.",
            "Friend groups on this iPhone, each with its own leaderboard.",
            "Older runs can show a second number by today's score rules. Your stored score stays."
        ])
    ]

    public static var newest: Int { entries.map(\.number).max() ?? 0 }
    /// `seen`: 0 until the page was opened once.
    public static func unseen(since seen: Int) -> Bool { seen < newest }
}
