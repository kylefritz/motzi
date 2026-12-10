# `f.input :user_id, as: :user_picker` in an ActiveAdmin form: a search-as-you-
# type member picker instead of a <select> of every user (3,500+ of them).
# Renders a mount point; app/javascript/entrypoints/user_picker.tsx fills it
# with the React picker, which posts the same field name the select did.
class UserPickerInput
  include Formtastic::Inputs::Base

  def to_html
    input_wrapping do
      label_html <<
        template.content_tag(:div, "", "data-whats-new": "member-picker", data: {
          user_picker: true,
          name: "#{object_name}[#{method}]",
          input_id: input_html_options[:id],
          user_id: object.public_send(method).presence
        }) <<
        template.vite_typescript_tag("user_picker.tsx")
    end
  end
end
