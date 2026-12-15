import SwiftUI

struct ModePicker: View {
    @EnvironmentObject var vpn: VPNManager
    let palette: Palette

    var body: some View {
        VStack(spacing: 7) {
            Picker("Режим работы", selection: Binding(
                get: { vpn.mode },
                set: { vpn.setMode($0) }
            )) {
                ForEach(RouteMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Режим работы")
            HStack(spacing: 0) {
                ForEach(RouteMode.allCases, id: \.self) { mode in
                    HStack(spacing: 3) {
                        Image(systemName: mode.icon)
                            .font(.system(size: 10, weight: .medium))
                        Text(mode.caption)
                            .font(Theme.body(10))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(vpn.mode == mode ? palette.light : Theme.muted)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                }
            }
        }
        .padding(8)
        .frame(minHeight: 72)
        .liquidGlass(RoundedRectangle(cornerRadius: 27, style: .continuous), tint: Color.black.opacity(0.12))
    }
}
