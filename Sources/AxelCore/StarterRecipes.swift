import AxelData
import Foundation

public enum StarterRecipes {
    public static let dailyDigestYAML = """
    axel: 1
    name: Daily digest
    when:
      every: day
      at: "10:00"
    steps:
      - read: mail.list
        with: { since_days: 2, limit: 60, preview_chars: 400 }
        as: mail
      - shape: filter
        from: mail
        where:
          - { field: subject, not_starts_with: "Daily digest" }
        as: mail
      - read: calendar.events
        with: { range: today }
        as: calendar
      - read: reminders.list
        with: { due: today_or_overdue }
        as: reminders
      - read: messages.recent
        with: { since_hours: 24, limit: 80 }
        as: messages
      - ask: |
          You write a daily digest that answers "What do I need to do today?".
          Decide what needs attention today:
          - A mail or message that asks the user a question, asks for a decision, has a deadline, or waits for a reply.
          - Skip newsletters, marketing, automatic notifications and chat noise. Count them in one line at the end.
          Reply format. Plain text only, no markdown symbols, no tables. At most 300 words. Use these headings in this order and leave out an empty heading. Put a blank line before each heading. Each item is its own short paragraph:
          Today's calendar
          Reminders due
          Needs your reply or action
          One or two sentences per item: who, what they want, and where it is (Mail, iMessage or WhatsApp). Most urgent first. List only items that need a reply or an action.
          Skipped
          One line, for example "Skipped 14 newsletters and notifications."
          Start the reply with the first heading. Write nothing before or after it.
        with: [calendar, reminders, mail, messages]
        as: digest
      - show: digest

    """

    public static func installIfEmpty(_ store: RecipeStore) throws {
        guard store.load(enabled: Set(Source.allCases)).isEmpty else { return }

        _ = try store.save(try RecipeCodec.decode(dailyDigestYAML), replacing: nil)
    }
}
