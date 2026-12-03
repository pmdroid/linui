#if os(macOS)
    import LinUICore
    import SwiftUI

    /// Settings › Experimental › Interaction, under Show input diagnostics:
    /// the unmeasured routing and geometry changes from PAS-3182. Each is off
    /// until switched on, and only applies while diagnostics are on.
    struct LiveInputTuningToggles: View {
        @State private var enabled: Set<LiveInputTuning.Option> = []

        var body: some View {
            ForEach(LiveInputTuning.Option.allCases, id: \.self) { option in
                Toggle(option.title, isOn: binding(option))
            }
            Text("Trial options for the Live Input Diagnostics matrix. They change how clicks are mapped "
                + "and delivered, and are recorded in every trace line and report row.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .onAppear {
                    enabled = Set(LiveInputTuning.Option.allCases.filter {
                        UserDefaults.standard.bool(forKey: $0.defaultsKey)
                    })
                }
        }

        private func binding(_ option: LiveInputTuning.Option) -> Binding<Bool> {
            Binding(
                get: { enabled.contains(option) },
                set: { isOn in
                    UserDefaults.standard.set(isOn, forKey: option.defaultsKey)
                    if isOn {
                        enabled.insert(option)
                    } else {
                        enabled.remove(option)
                    }
                }
            )
        }
    }
#endif
