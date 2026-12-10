# The week picker (a calendar where you pick a whole Sunday–Saturday week).
# The server renders a plain <select> of the weeks a form allows; the
# week_picker Vite entrypoint (app/javascript/lib/weekPicker.ts) turns it into
# the calendar. Week ids come only from here (Time#week_id and
# Time.zone.from_week_id), so the browser never computes one: each option
# carries its Sunday's date, and the calendar finds weeks by that date.
#
# Used by Ezra's "New pizza week" form and the admin menu form.
module WeekPicker
  # Type names for the "Has a … menu" reason when a week is taken.
  TYPE_NAMES = { "regular" => "regular", "holiday" => "holiday", "preorder" => "pre-order" }.freeze

  module_function

  # count week ids starting with the week of from, e.g. ["26w50", "26w51", …].
  def week_ids(count:, from: Time.zone.now)
    (0...count).map { |i| (from + i.weeks).week_id }.uniq
  end

  def sunday(week_id)
    Time.zone.from_week_id(week_id).to_date
  end

  # "Sun Dec 13 – Sat Dec 19"
  def range_label(week_id)
    sun = sunday(week_id)
    "#{sun.strftime('%a %b %-d')} – #{(sun + 6).strftime('%a %b %-d')}"
  end

  # The <select> label, readable without JS: "Sun Dec 13 – Sat Dec 19 · 26w51 (this week; has regular)"
  def label(week_id, note: nil)
    notes = []
    notes << "this week" if week_id == Time.zone.now.week_id
    notes << note if note.present?
    suffix = notes.any? ? " (#{notes.join('; ')})" : ""
    "#{range_label(week_id)} · #{week_id}#{suffix}"
  end

  # One option for options_for_select / a Formtastic collection.
  #   note:     short text shown on the week's row ("has regular")
  #   disabled: can't be picked (reason says why, for hover and screen readers)
  #   taken:    menu types that already have this week; with a type_source on
  #             the select, the picker disables the week when that type is chosen
  def option(week_id, note: nil, disabled: false, reason: nil, taken: [])
    data = { sunday: sunday(week_id).iso8601 }
    data[:note] = note if note.present?
    data[:reason] = reason if reason.present?
    data[:taken] = taken.join(",") if taken.any?
    [ label(week_id, note: note), week_id, { disabled: disabled, data: data } ]
  end

  # Data attributes for the <select>. type_source is the id of a select whose
  # value is a menu type (the admin's Menu type).
  def select_data(type_source: nil)
    data = { week_picker: true, this_week: sunday(Time.zone.now.week_id).iso8601 }
    if type_source
      data[:type_source] = type_source
      data[:type_names] = TYPE_NAMES.to_json
    end
    data
  end
end
