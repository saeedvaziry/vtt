import SwiftUI
import VTTCore

struct SoundSettings: View {
    @Bindable var controller: AppController
    @State private var audition: SoundSet?
    @State private var playbackID = UUID()

    var body: some View {
        SettingsScroll {
            PreferenceGroup {
                PreferenceToggle(title: "Play feedback sounds", isOn: $controller.settings.soundsEnabled)
                Divider()
                PreferenceRow(title: "Volume") {
                    OrbitIcon(.volumeOff).foregroundStyle(.secondary)
                    Slider(value: $controller.settings.soundVolume, in: 0...1) { Text("Sound volume") }
                        .labelsHidden()
                        .frame(maxWidth: 216)
                    OrbitIcon(.volume, size: 16).foregroundStyle(.secondary)
                    Text(controller.settings.soundVolume, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                }
            }

            PreferenceGroup(title: "Sound packs") {
                ForEach(SoundSet.allCases) { set in
                    if set != SoundSet.allCases.first { Divider() }
                    packRow(set)
                }
            }
        }
        .task(id: playbackID) {
            guard let audition else { return }
            // Match the start, stop and optional completion cues in SoundPlayer.
            do { try await Task.sleep(for: .milliseconds(audition.hasDoneCue ? 2450 : 1850)) }
            catch { return }
            self.audition = nil
        }
    }

    private func packRow(_ set: SoundSet) -> some View {
        let selected = controller.settings.soundSet == set
        let playing = audition == set
        return HStack(spacing: 10) {
            Button {
                controller.settings.soundSet = set
            } label: {
                HStack(spacing: 12) {
                    OrbitIcon(selected ? .checkCircle : .circle, size: 17)
                        .foregroundStyle(selected ? Color.primary : Color.secondary.opacity(0.55))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(set.displayName).fontWeight(.medium)
                        Text(set.character).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])

            Button {
                controller.auditionSoundSet(set)
                audition = set
                playbackID = UUID()
            } label: {
                Label(playing ? "Playing" : "Audition", orbit: playing ? .waveform : .play, size: 13)
                    .font(.callout.weight(.medium))
                    .frame(width: 78)
            }
            .controlSize(.small)
            .accessibilityLabel("Audition \(set.displayName)")
        }
        .padding(.vertical, 6)
    }
}
