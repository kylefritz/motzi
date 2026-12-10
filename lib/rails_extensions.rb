require "active_support"
require "active_support/core_ext/object/json"

class BigDecimal
  # rails encodes pg decimals to string by default
  # instead suffer the *loss of percision* and encode them as floats
  # https://github.com/rails/rails/issues/25017
  def as_json(*)
    to_f
  end
end

class ActiveSupport::TimeWithZone
  def cweek
    # cweek starts on monday, we start our weeks on sunday
    # https://stackoverflow.com/questions/6720736/week-number-of-the-year-kinda
    (to_datetime + 1.day).cweek
  end

  def week_id
    effective_yr = (if cweek == 1
      (self + 1.day).end_of_week.year
                    elsif cweek > 51
      self.beginning_of_week.year
                    else
      self.year
    end)

    yr = effective_yr.to_s[2..]
    wk = cweek.to_s.rjust(2, "0")
    [ yr, wk ].join("w")
  end

  def prev_week_id
    (self - 1.week).week_id
  end
end

class ActiveSupport::TimeZone
  # The Sunday 9am that starts a week id. A Motzi week is the ISO week of the
  # day after (see TimeWithZone#cweek), so week N starts the Sunday before ISO
  # week N's Monday. The old version started from January 1st and was a week
  # early all year when January 1st fell on a Sunday, or on a Saturday after a
  # 52-week year (2011, 2017, 2022, 2023, 2028, 2034); see WeekPickerTest.
  def from_week_id(week_id)
    yr, num_weeks = week_id.split("w")
    week1_monday = Date.commercial(2000 + yr.to_i, 1, 1)
    sunday = week1_monday + ((num_weeks.to_i - 1) * 7) - 1
    ActiveSupport::TimeZone["America/New_York"].local(sunday.year, sunday.month, sunday.day, 9)
  end
end
