// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// About: what Gapir is, what it is built on, and its license.
struct AboutView: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .padding(.top, 34)

            Text(verbatim: "Gapir")
                .font(.system(size: 26, weight: .bold))
                .padding(.top, 10)

            Text("Versiya \(version)")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 2)

            Text("Bosib turing, gapiring, qöyib yuboring. Nutqingiz şu kompyuterning özida matnga aylanadi.")
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
                .padding(.horizontal, 30)

            VStack(alignment: .leading, spacing: 12) {
                CreditRow(
                    title: "tinyasr",
                    detail: "Nutqni taniş kutubxonasi va modellari. Muallif: dkaraush. GPL-3.0-or-later. Kutubxona versiyasi: \(ASREngine.libraryVersion).",
                    link: URL(string: "https://github.com/dkaraush/tinyasr")
                )
                CreditRow(
                    title: "kotib.ai",
                    detail: "Özbek tili modeli kotib.ai bilan hamkorlikda öqitilgan.",
                    link: URL(string: "https://kotib.ai/")
                )
                CreditRow(
                    title: "Silero VAD",
                    detail: "Nutq bor-yöqligini aniqlaş. MIT litsenziyasi.",
                    link: URL(string: "https://github.com/snakers4/silero-vad")
                )
                CreditRow(
                    title: "YODAS v3",
                    detail: "Modellar asosan şu ovozlar töplamida öqitilgan. CC BY 3.0.",
                    link: URL(string: "https://huggingface.co/datasets/espnet/yodas3")
                )
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 24)
            .padding(.top, 22)

            Text("Gapir erkin dastur: GNU General Public License, 3-versiya yoki undan keyingisi (GPL-3.0-or-later) asosida tarqatiladi. Heç qanday kafolat berilmaydi.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 30)
                .padding(.top, 16)

            if let license = URL(string: "https://www.gnu.org/licenses/gpl-3.0.html") {
                Link("Litsenziya matni", destination: license)
                    .font(.footnote)
                    .padding(.top, 6)
            }

            Spacer(minLength: 22)
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct CreditRow: View {
    let title: String
    let detail: LocalizedStringKey
    let link: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let link {
                Link(destination: link) {
                    HStack(spacing: 4) {
                        Text(verbatim: title).fontWeight(.semibold)
                        Image(systemName: "arrow.up.right")
                            .font(.caption2.weight(.bold))
                    }
                }
            } else {
                Text(verbatim: title).fontWeight(.semibold)
            }
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
