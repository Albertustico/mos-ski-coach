import MosCoachCore
import MosFusion
import MosStore
import SwiftData
import SwiftUI

struct PhoneOptions: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView { PhoneCoach().padding(16) }
                .background(MosColor.background)
                .navigationTitle("Timing exercises")
                .toolbar { Button("Done") { dismiss() } }
        }
    }
}

struct PhoneCoach: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("iPhone coach", systemImage: "waveform").font(MosFont.of(22, .semibold))
            ForEach(PhoneExercise.allCases, id: \.self) { exercise in
                let selected = model.mode != .track && model.phoneExercise == exercise
                Button {
                    model.choosePhone(exercise, liveHints: model.liveAudio)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? MosColor.iceBlue : MosColor.secondary)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(exercise.title).font(MosFont.of(17, .medium))
                            Text(exercise.instruction).font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.padding(16).background(MosColor.tile, in: RoundedRectangle(cornerRadius: 24))
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
            Button { model.choosePhone(nil) } label: {
                Label("Track without audio", systemImage: model.mode == .track ? "checkmark.circle.fill" : "speaker.slash")
                    .font(MosFont.of(16, .medium)).frame(minHeight: 44)
            }.buttonStyle(.plain)
            if model.mode != .track {
                Toggle("Live timing hints", isOn: Binding(get: { model.liveAudio && !model.liftOnly }, set: {
                    model.choosePhone(model.phoneExercise, liveHints: $0)
                })).disabled(model.liftOnly).tint(MosColor.iceBlue)
                Text(model.muted ? "Coach muted. Your turns are still recorded." :
                     model.liftOnly ? "Chairlift only is on in Audio coaching." :
                     model.liveAudio ? "Headphones required on the slope. Hints pause when readings are uncertain." :
                     "With headphones, hear your last complete set at a stop or on the lift.")
                    .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
        }.disabled(!model.phoneCanChoose)
        .padding(20).instrumentCard(32)
        if !model.phoneCanChoose {
            Text("Choose an exercise before you start or at a confirmed stop.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
        }
    }
}

struct PhoneProgress: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.active && model.live.state == .run && !model.paused {
                if model.mode == .track {
                    Text("Tracking without audio")
                } else if model.live.stale || !model.gpsOK || model.live.knownSpeed == nil {
                    Text("Waiting for motion and precise GPS")
                } else {
                    let n = model.phonePractice.count
                    Text(model.phoneExercise.title).font(MosFont.of(18, .medium))
                    HStack(spacing: 5) {
                        ForEach(0..<8, id: \.self) { i in
                            Capsule().fill(i < n ? MosColor.iceBlue : MosColor.line).frame(height: 8)
                        }
                    }.accessibilityLabel("\(n) of 8 turns in the next set")
                    if let block = model.phonePractice.latest {
                        Text(model.phoneExercise.message(met: block.meets(model.phoneExercise)))
                    }
                }
            } else if let last = model.phoneLast, !model.hidesScores {
                PhoneTimingCard(timing: last)
            } else {
                Label("iPhone in your thigh pocket", systemImage: "iphone")
                    .font(MosFont.of(17, .medium))
                Text("Keep it snug. Start once, lock the screen and put it away. Lifts and stops are detected automatically.")
                    .foregroundStyle(MosColor.secondary)
            }
        }.font(MosFont.of(14)).frame(maxWidth: .infinity, alignment: .leading).padding(18).instrumentCard(30)
    }
}

struct PhoneTimingCard: View {
    let timing: PhoneRunTiming
    var body: some View {
        if let block = timing.blocks.last {
            VStack(alignment: .leading, spacing: 12) {
                Caps("Last eight linked turns", size: 12, color: MosColor.text)
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(0..<8, id: \.self) { i in
                        let right = i.isMultiple(of: 2) == block.firstRight
                        VStack(spacing: 6) {
                            Text(Show.decimal(block.durations[i])).font(MosFont.of(11)).minimumScaleFactor(0.7).lineLimit(1)
                            RoundedRectangle(cornerRadius: 6)
                                .fill(right ? MosColor.iceBlue : MosColor.deepTeal)
                                .frame(height: 60 * CGFloat(block.durations[i] / (block.durations.max() ?? 1)))
                            Text(right ? "R" : "L").font(MosFont.of(11, .medium))
                        }.frame(maxWidth: .infinity).accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(right ? "Right" : "Left") turn, \(Show.decimal(block.durations[i])) seconds")
                    }
                }
                Text("Median \(Show.decimal(block.medianSeconds)) s  ·  \(block.evenPairs)/4 even pairs").font(MosFont.of(15, .medium))
                Text("\(timing.successes(.steady)) of \(timing.blocks.count) sets steady. A set needs eight alternating turns without a gap.")
                    .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
        } else {
            Text("No complete set of eight turns yet.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
        }
    }
}

/// Compare saved phone runs only. Never decode a full track to draw this card.
struct PhoneComparison: View {
    let runs: [Run]
    var body: some View {
        let eligible = runs.filter { PhoneRunTiming.usable($0.summary) && $0.turnCount > 0 }.sorted { $0.start > $1.start }
        if let recent = eligible.first {
            VStack(alignment: .leading, spacing: 14) {
                Caps("iPhone · recent runs", size: 12, color: MosColor.text)
                ForEach(Array(eligible.prefix(2))) { run in
                    NavigationLink(value: Route.run(run.persistentModelID)) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(Show.shortDay(run.shownStart)) · \(Show.clock(run.shownStart))").font(MosFont.of(15, .medium))
                                Text("\(run.turnCount) turns · \(Show.distance(run.distance))").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                            }
                            Spacer()
                            Text(run.summary.phone?.rhythm.map { Show.int($0) + "%" } ?? "--").font(MosFont.of(23, .medium))
                            Image(systemName: "chevron.right").font(.caption)
                        }.frame(minHeight: 48).contentShape(Rectangle())
                    }
                }
                Text("Rhythm from a linked section of eight turns. Terrain and snow can differ.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                NavigationLink(value: Route.day(Calendar.ski.startOfDay(for: recent.shownStart))) {
                    Label("Open latest ski day", systemImage: "map").font(MosFont.of(15, .medium)).frame(minHeight: 44)
                }
            }.padding(20).instrumentCard(32)
        }
    }
}
