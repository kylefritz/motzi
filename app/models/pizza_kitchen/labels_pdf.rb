# The box labels as a PDF, one page per Avery sheet. Printing the web page
# left the result to the browser: some add the page's URL and date, and
# shrink everything to make room, so nothing lands on its label. A PDF has no
# browser header, says its page is US letter, and asks not to be scaled; only
# the print dialog's own "Fit" can still move things.
#
# `test_sheet` draws the same sheet's label outlines, to check on plain paper.
class PizzaKitchen::LabelsPdf
  FONT_DIR = Rails.root.join("vendor/fonts")
  FONTS = {
    "Oswald" => { normal: "Oswald-Medium.ttf" },
    "Raleway" => { normal: "Raleway-Regular.ttf", bold: "Raleway-Bold.ttf", italic: "Raleway-Italic.ttf" }
  }.freeze
  INK = "2E2927".freeze
  INK_SOFT = "6B615B".freeze

  # Type sizes in points, padding in inches; the same as the on-screen
  # preview's (pizza_kitchen.scss). toppings_lines and note_lines are the most
  # lines each may take.
  STYLES = {
    "5163" => { pad_y: 0.14, pad_x: 0.18, gap: 1.5, time: 30, day: 12, count: 10, name: 18, pizza: 13, detail: 11,
                long_note: 9.5, toppings_lines: 2, note_lines: 3 },
    "5164" => { pad_y: 0.22, pad_x: 0.24, gap: 3, time: 40, day: 12, count: 12, name: 24, pizza: 17, detail: 14,
                long_note: 12, toppings_lines: 3, note_lines: 6 },
    "5162" => { pad_y: 0.08, pad_x: 0.16, gap: 0, time: 18, day: 9, count: 7.5, name: 12, pizza: 10, detail: 8.5,
                long_note: 8.5, toppings_lines: 1, note_lines: 1 }
  }.freeze
  LONG_NOTE = 90

  def initialize(sheet_id)
    @sheet = PizzaKitchen::SHEETS.fetch(sheet_id)
    @style = STYLES.fetch(sheet_id)
  end

  # labels: PizzaKitchen.labels_for(day)
  def render(labels)
    document do
      labels.each_slice(@sheet[:per_sheet]).with_index do |page, i|
        @pdf.start_new_page if i.positive?
        page.each_with_index { |label, spot| draw_label(label, *corner(spot)) }
      end
    end
  end

  def test_sheet
    document do
      @sheet[:per_sheet].times do |spot|
        left, top = corner(spot)
        @pdf.stroke_color INK
        @pdf.line_width 0.75
        @pdf.stroke_rounded_rectangle [ left, top ], width, height, 6
      end
      left, top = corner(0)
      x = left + pad_x
      y = top - pad_y
      y = block("Test sheet: #{@sheet[:name]}", x, y, size: @style[:pizza], style: :bold, lines: 2)
      [ "Each box should measure #{@sheet[:size]}.", "Hold this behind a label sheet, up to a light.",
        "Too small? Print at 100%, not Fit." ].each { |text| y = block(text, x, y, size: @style[:detail], lines: 2) }
    end
  end

  private

  def document
    @pdf = Prawn::Document.new(page_size: "LETTER", margin: 0, print_scaling: :none, compress: true,
                               info: { Title: "Pizza labels" })
    FONTS.each do |family, files|
      @pdf.font_families.update(family => files.transform_values { |file| FONT_DIR.join(file).to_s })
    end
    yield
    @pdf.render
  end

  def width = @sheet[:width] * 72
  def height = @sheet[:height] * 72
  def pad_x = @style[:pad_x] * 72
  def pad_y = @style[:pad_y] * 72
  def inner_width = width - (2 * pad_x)

  # Top-left corner of the sheet's nth label, across then down, in points
  # from the page's bottom left
  def corner(spot)
    row, col = spot.divmod(@sheet[:cols])
    [ (@sheet[:left] + (col * @sheet[:h_pitch])) * 72, 792 - ((@sheet[:top] + (row * @sheet[:v_pitch])) * 72) ]
  end

  def draw_label(label, left, top)
    x = left + pad_x
    y = top - pad_y
    bottom = top - height + pad_y

    day_size, count_size = @style.values_at(:day, :count)
    right_line(label.day.upcase, left, y, size: day_size)
    right_line(label.count.upcase, left, y - (day_size * 1.2), size: count_size)
    y = line(label.time, x, y, size: @style[:time], font: "Oswald", leading: 1.05) - @style[:gap]
    y = line(label.name, x, y, size: @style[:name], style: :bold) - @style[:gap]
    y = line(label.pizza, x, y, size: @style[:pizza], style: :bold) - @style[:gap]
    y = block(label.toppings, x, y, size: @style[:detail], lines: @style[:toppings_lines]) - @style[:gap]
    return unless label.note

    size = label.note.length > LONG_NOTE ? @style[:long_note] : @style[:detail]
    fits = ((y - bottom + 1) / (size * 1.2)).floor
    block("Note: #{label.note}", x, y, size: size, style: :italic, lines: [ @style[:note_lines], fits ].min)
  end

  # One line, cut with "…" if it's too wide. Returns the y below it.
  def line(text, x, y, size:, font: "Raleway", style: :normal, leading: 1.2)
    @pdf.font(font, style: style) do
      put(cut(printable(text), size), x, y, size, leading)
    end
    y - (size * leading)
  end

  # Right-aligned in the label, in the accent font
  def right_line(text, left, y, size:)
    @pdf.font("Oswald") do
      text = printable(text)
      put(text, left + pad_x + inner_width - @pdf.width_of(text, size: size), y, size, 1.2, color: INK_SOFT)
    end
  end

  # Wrapped text, at most `lines` lines, the last cut with "…". Returns the y below it.
  def block(text, x, y, size:, lines:, style: :normal)
    return y if lines < 1

    @pdf.font("Raleway", style: style) do
      wrapped = wrap(printable(text), size)
      wrapped = wrapped.first(lines - 1) << cut(wrapped.drop(lines - 1).join(" "), size) if wrapped.size > lines
      wrapped.each do |row|
        put(row, x, y, size, 1.2)
        y -= size * 1.2
      end
    end
    y
  end

  def put(text, x, y, size, leading, color: INK)
    @pdf.fill_color color
    # the baseline sits about a font size below the top of its line
    @pdf.draw_text text, at: [ x, y - (size * (leading + 0.75) / 2) ], size: size
  end

  def wrap(text, size)
    text.split(" ").each_with_object([]) do |word, rows|
      joined = rows.any? ? "#{rows.last} #{word}" : word
      if rows.any? && fits?(joined, size)
        rows[-1] = joined
      else
        rows << cut(word, size)
      end
    end
  end

  def cut(text, size)
    return text if fits?(text, size)

    text = text.chop until text.empty? || fits?("#{text.rstrip}…", size)
    "#{text.rstrip}…"
  end

  def fits?(text, size)
    @pdf.width_of(text, size: size) <= inner_width
  end

  # The text without characters the current font can't draw (an emoji in a
  # note would print as an empty box)
  def printable(text)
    glyphs = @pdf.font.ttf.cmap.unicode.first
    text.to_s.unicode_normalize(:nfc).gsub(/[[:space:]]+/, " ").each_char.select { |c| glyphs[c.ord].positive? }.join.squish
  end
end
