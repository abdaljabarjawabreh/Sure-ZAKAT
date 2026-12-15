# The Zakat dates ahead: years ending, animals, planned payments and Zakat
# al-Fitr. Behind the calendar card, the calendar file and the reminders.
class Zakat::Schedule
  # `key` stays the same for the same event, so a calendar updates it and a
  # reminder is sent once.
  Event = Data.define(:key, :kind, :title, :date, :amount) do
    def days_left(today = Date.current) = (date - today).to_i
    def icon = ICONS.fetch(kind)
  end

  ICONS = { money: "scale", animals: "paw-print", payment: "hand-coins", fitr: "wheat", dependant: "users" }.freeze
  # Days before a date that a reminder goes out.
  REMINDER_DAYS = [ 30, 7 ].freeze
  HORIZON = 370

  def initialize(user, tracker: nil)
    @user = user
    @tracker = tracker || Zakat::Tracker.new(user)
    @calculator = @tracker.calculator
  end

  # From today on, soonest first. Receipts ending the same day are one event.
  def events
    @events ||= (money_events + animal_events + payment_events + fitr_events + dependant_events)
                .select { |e| e.date >= Date.current && e.date <= Date.current + HORIZON }.sort_by { |e| [ e.date, e.title ] }
  end

  # Events inside the widest reminder window.
  def near = events.select { |e| e.days_left <= REMINDER_DAYS.max }

  # Events with a reminder to send now, as [event, days_before]. A reminder
  # missed on its day goes out on the next run.
  def due_reminders
    sent = @user.zakat_reminders.pluck(:event_key, :event_on, :days_before).to_set
    near.filter_map do |event|
      step = REMINDER_DAYS.select { |days| event.days_left <= days }.min
      [ event, step ] unless sent.include?([ event.key, event.date, step ])
    end
  end

  def mark_sent(reminders)
    rows = reminders.map { |event, days| { user_id: @user.id, event_key: event.key, event_on: event.date, days_before: days } }
    ZakatReminder.insert_all(rows, unique_by: :index_zakat_reminders_once) if rows.any?
  end

  # An iCalendar file with an alert 30 and 7 days before each date.
  def to_ical
    lines = [ "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Sure//Zakat//EN", "CALSCALE:GREGORIAN", "X-WR-CALNAME:#{escape(I18n.t("zakat.schedule.calendar_name"))}" ]
    events.each { |event| lines.concat(ical_event(event)) }
    lines << "END:VCALENDAR"
    lines.map { |line| fold(line) }.join("\r\n") + "\r\n"
  end

  private
    def money_events
      @tracker.open_cycles.select { |c| c.status == "active" }.group_by(&:ends_on).map do |date, cycles|
        amount = cycles.sum(0.to_d) { |c| @tracker.expected_on(c) }
        event("money-#{date.iso8601}", :money, I18n.t("zakat.schedule.money"), date, amount)
      end
    end

    def animal_events
      return [] unless @user.zakat_settings.livestock_enabled?

      @user.zakat_herd_years.where(status: "active").map do |year|
        title = I18n.t("zakat.schedule.animals", category: I18n.t("zakat.categories.#{year.category}"))
        event("herd-#{year.id}", :animals, title, year.ends_on)
      end
    end

    def payment_events
      return [] unless @user.zakat_settings.planning_enabled?

      @user.zakat_payments.planned.map do |payment|
        title = payment.recipient.present? ? I18n.t("zakat.schedule.payment_to", name: payment.recipient) : I18n.t("zakat.schedule.payment")
        event("payment-#{payment.id}", :payment, title, payment.planned_on, @calculator.convert(payment.amount, payment.currency))
      end
    end

    def fitr_events
      return [] unless @user.zakat_settings.family_enabled?

      fitr = Zakat::Fitr.new(@user)
      return [] if fitr.unpaid.empty?

      [ event("fitr-#{fitr.hijri_year}", :fitr, I18n.t("zakat.schedule.fitr", count: fitr.unpaid.size), fitr.eid_on) ]
    end

    def dependant_events
      return [] unless @user.zakat_settings.family_enabled?

      @user.zakat_dependants.active.includes(:zakat_cycles).reject(&:exempt?).flat_map do |dependant|
        dependant.zakat_cycles.select { |c| c.status == "active" }.group_by(&:ends_on).keys.map do |date|
          event("dependant-#{dependant.id}-#{date.iso8601}", :dependant, I18n.t("zakat.schedule.dependant", name: dependant.name), date)
        end
      end
    end

    def event(key, kind, title, date, amount = nil)
      Event.new(key: key, kind: kind, title: title, date: date, amount: (amount if amount&.positive?))
    end

    # No amounts: a calendar is often shared or shown on a lock screen.
    def ical_event(event)
      alarms = REMINDER_DAYS.flat_map do |days|
        [ "BEGIN:VALARM", "ACTION:DISPLAY", "DESCRIPTION:#{escape(event.title)}", "TRIGGER:-P#{days}D", "END:VALARM" ]
      end
      [ "BEGIN:VEVENT", "UID:#{event.key}@sure-zakat", "DTSTAMP:#{Time.current.utc.strftime("%Y%m%dT%H%M%SZ")}",
        "DTSTART;VALUE=DATE:#{event.date.strftime("%Y%m%d")}", "SUMMARY:#{escape(event.title)}", *alarms, "END:VEVENT" ]
    end

    def escape(text) = text.to_s.gsub(/[\\,;]/) { |char| "\\#{char}" }.gsub(/\R/, "\\n")

    # Lines longer than 75 bytes continue on the next, after a space.
    def fold(line)
      parts = [ +"" ]
      line.each_char do |char|
        parts << +" " if parts.last.bytesize + char.bytesize > 75
        parts.last << char
      end
      parts.join("\r\n")
    end
end
