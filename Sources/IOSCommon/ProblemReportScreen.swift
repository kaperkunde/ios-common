#if os(iOS)
  import SwiftUI

  /// Its texts are looked up in the app's own string catalog, so an app can translate them.
  @available(iOSApplicationExtension, unavailable)
  struct ProblemReportScreen: View {
    private struct Notice {
      var title: LocalizedStringKey
      /// From the app or the system, so already in the person's language.
      var detail: String?
      var closes = false
    }

    private let outbox: ReportOutbox
    /// What the app says its log holds, already in the person's language.
    private let logContents: String?
    @State private var draft: ReportDraft
    @State private var unsent: [ProblemReport] = []
    @State private var isSending = false
    @State private var notice: Notice?
    @AppStorage(ProblemReporter.shakeKey) private var opensOnShake = true
    @Environment(\.dismiss) private var dismiss

    init(draft: ReportDraft, logContents: String?, outbox: ReportOutbox) {
      _draft = State(initialValue: draft)
      self.logContents = logContents
      self.outbox = outbox
    }

    var body: some View {
      NavigationStack {
        Form {
          Section {
            TextField("What went wrong?", text: $draft.text, axis: .vertical)
              .lineLimit(5...12)
          } footer: {
            switch draft.problem {
            case .tooShort: Text("Write at least 10 characters.")
            case .tooLong: Text("This is too long to send.")
            case nil: EmptyView()
            }
          }
          Section {
            Toggle("Attach app version and device details", isOn: $draft.includesAbout)
            if draft.includesAbout {
              Text(verbatim: draft.about).font(.footnote).foregroundStyle(.secondary)
            }
          }
          if !draft.log.isEmpty {
            logSection(Text("Attach the app's log"), log: draft.log, isOn: $draft.includesLogs) {
              if let logContents { Text(verbatim: logContents) }
            }
          }
          ForEach($draft.privateParts) { $part in privateSection($part) }
          if !unsent.isEmpty {
            Section("Not sent yet") {
              ForEach(unsent) { report in unsentRow(report) }
            }
          }
          Section {
            Toggle("Shake to report a problem", isOn: $opensOnShake)
          }
        }
        .disabled(isSending)
        .navigationTitle("Report a problem")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { dismiss() }
          }
          ToolbarItem(placement: .confirmationAction) {
            if isSending {
              ProgressView()
            } else {
              Button("Send") {
                if let report = draft.finished() { send(report, isDraft: true) }
              }
              .disabled(draft.problem != nil)
            }
          }
        }
        .alert(
          Text(notice?.title ?? ""),
          isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } }),
          presenting: notice
        ) { notice in
          Button("OK") { if notice.closes { dismiss() } }
        } message: { notice in
          if let detail = notice.detail { Text(verbatim: detail) }
        }
      }
      .interactiveDismissDisabled(!draft.text.isEmpty)
      .task { unsent = await outbox.unsent() }
    }

    private func privateSection(_ part: Binding<ReportDraft.PrivatePart>) -> some View {
      let title = Text(verbatim: part.wrappedValue.title)
      return logSection(title, log: part.wrappedValue.log.text, isOn: part.isIncluded) {
        Text("This can be private. It is only sent if you turn it on.")
      }
    }

    private func logSection(
      _ title: Text, log: String, isOn: Binding<Bool>, @ViewBuilder footer: () -> some View
    ) -> some View {
      Section {
        Toggle(isOn: isOn) { title }
        // Also while it is off, so that it can be read before it is agreed to.
        NavigationLink("Read it first") { LogScreen(title: title, log: log) }
      } footer: {
        footer()
      }
    }

    private func unsentRow(_ report: ProblemReport) -> some View {
      VStack(alignment: .leading, spacing: 8) {
        Text(verbatim: report.text).lineLimit(2)
        Text(report.date, format: .dateTime).font(.footnote).foregroundStyle(.secondary)
        HStack {
          Button("Send again") { send(report, isDraft: false) }
          Spacer()
          Button("Delete", role: .destructive) {
            Task {
              await outbox.discard(report.id)
              unsent = await outbox.unsent()
            }
          }
        }
        // Else a tap anywhere in the row presses both.
        .buttonStyle(.borderless)
      }
    }

    private func send(_ report: ProblemReport, isDraft: Bool) {
      isSending = true
      // Goes on when the screen is closed.
      Task {
        do {
          let answer = try await outbox.send(report)
          if isDraft { draft.startAgain() }
          unsent = await outbox.unsent()
          // Stays open for what is still written or waits.
          notice = Notice(title: "Sent. Thank you!", detail: answer, closes: draft.text.isEmpty && unsent.isEmpty)
        } catch {
          unsent = await outbox.unsent()
          let isKept = unsent.contains { $0.id == report.id }
          // Else the words are only in the text field.
          if isDraft && isKept { draft.startAgain() }
          notice = Notice(
            title: isKept
              ? "Not sent. It is kept, and you can send it again from here."
              : "Not sent. Please try again.",
            detail: error is any LocalizedError || error is URLError ? error.localizedDescription : nil)
        }
        isSending = false
      }
    }
  }

  private struct LogScreen: View {
    let title: Text
    let lines: [Substring]

    init(title: Text, log: String) {
      self.title = title
      lines = log.split(separator: "\n")
    }

    var body: some View {
      ScrollView {
        // One text of all lines would be too tall to draw.
        LazyVStack(alignment: .leading, spacing: 4) {
          ForEach(lines.indices, id: \.self) { Text(verbatim: String(lines[$0])) }
        }
        .font(.caption.monospaced())
        .textSelection(.enabled)
        .padding()
      }
      .navigationTitle(title)
      .navigationBarTitleDisplayMode(.inline)
    }
  }
#endif
