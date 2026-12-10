class Item < ApplicationRecord
  has_many :menu_items
  has_many :menus, through: :menu_items
  # restrict: order_items are the financial record of what was sold — archive
  # items instead of deleting (admin's delete_item already checks deletable?)
  has_many :order_items, dependent: :restrict_with_error
  has_paper_trail
  has_one_attached :image
  before_save :name_new_image
  default_scope { order(Arel.sql("LOWER(items.name)")) }

  scope :active, -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }

  def archived?
    archived_at.present?
  end

  def archive!
    update!(archived_at: Time.current)
  end

  def unarchive!
    update!(archived_at: nil)
  end

  def deletable?
    menu_items.none? && order_items.none?
  end

  # Stock: how many there are to sell across every menu (the Dana Bechert
  # cups), on top of any per-day or per-week limit on a menu. nil is no stock
  # count; 0 is sold out. Orders count from stock_counted_from, which moves
  # to now whenever the stock is set, so setting it again is a restock.
  validates :stock, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  before_save :restart_stock_count, if: :will_save_change_to_stock?

  def stocked?
    !stock.nil?
  end

  # How many sold (on any menu) since the stock was set: { item_id => count }
  def self.sold_since_stocked(items)
    items = items.select(&:stocked?)
    return {} if items.empty?

    conditions = items.map do |item|
      sanitize_sql_array([ "(order_items.item_id = ? AND order_items.created_at >= ?)", item.id, item.stock_counted_from ])
    end
    OrderItem.where(conditions.join(" OR ")).group(:item_id).sum(:quantity)
  end

  # What's left of the stock, or nil when the item has none
  def stock_left(sold = nil)
    return unless stocked?

    sold ||= Item.sold_since_stocked([ self ]).fetch(id, 0)
    [ stock - sold, 0 ].max
  end

  PAY_IT_FORWARD_ID = -1
  def self.pay_it_forward
    self.find_by(id: PAY_IT_FORWARD_ID)
  end

  def pay_it_forward?
    self.id == PAY_IT_FORWARD_ID
  end

  # A PDF upload is shown as a picture of its first page, this big at most.
  MENU_IMAGE_SIZE = { resize_to_limit: [ 1200, 1200 ] }.freeze

  def image_path
    return unless image.attached?

    url_helpers = Rails.application.routes.url_helpers
    if image.image? || !image.previewable?
      url_helpers.rails_blob_path(image, only_path: true)
    else
      url_helpers.rails_representation_path(image.representation(MENU_IMAGE_SIZE), only_path: true)
    end
  end

  # An image's URL ends in its filename, so it's named after the item
  # ("plain-red-pizza.jpg"), never the uploaded file ("pizza-imagev23.png").
  # The migration 20261210130000 renamed the images uploaded before this.
  def self.image_filename(name, extension)
    base = name.to_s.parameterize.presence || "item"
    extension = extension.to_s.downcase
    extension.present? ? "#{base}.#{extension}" : base
  end

  # Pizza photos, uploaded from a phone in the pizza kitchen. Each size is a
  # JPEG variant, so a 10 MB (or HEIC) original is never what gets served.
  PHOTO_TYPES = %w[image/jpeg image/png image/webp image/heic image/heif image/gif].freeze
  PHOTO_MAX_BYTES = 10.megabytes
  PHOTO_THUMB = { resize_to_fill: [ 160, 160 ], format: :jpeg }.freeze # kitchen, 80px
  PHOTO_MENU = { resize_to_limit: [ 1200, 1200 ], format: :jpeg }.freeze # Pizza tab
  PHOTO_EMAIL = { resize_to_fill: [ 960, 640 ], format: :jpeg }.freeze # email, 480px wide

  # What's wrong with an uploaded photo, in words for the person uploading it,
  # or nil when it's fine: a picture (judged by its bytes, not the name or the
  # type the browser sent) of PHOTO_MAX_BYTES at most. The pizza kitchen and
  # the menu builder's "create a new item" form both check with this.
  def self.photo_problem(upload)
    if upload.size > PHOTO_MAX_BYTES
      return "Photo is too big: #{PHOTO_MAX_BYTES / 1.megabyte} MB at most."
    end

    type = Marcel::MimeType.for(upload.tempfile, name: upload.original_filename, declared_type: upload.content_type)
    upload.tempfile.rewind
    "Photo needs to be a picture (JPEG, PNG, HEIC or WebP)." unless PHOTO_TYPES.include?(type)
  end

  # A photo (or an admin's PDF) that can be shown at one of the sizes above
  def photo(size)
    image.representation(size) if image.attached? && image.representable?
  end

  # The Pizza tab's picture: a resized copy, or the file itself when it can't be resized
  def photo_path
    representation = photo(PHOTO_MENU)
    return image_path unless representation

    Rails.application.routes.url_helpers.rails_representation_path(representation, only_path: true)
  end

  private

  def restart_stock_count
    self.stock_counted_from = stock.nil? ? nil : Time.current
  end

  # Only a newly attached image (the kitchen, ActiveAdmin, or attach); a
  # renamed item keeps its photo's name.
  def name_new_image
    blob = attachment_changes["image"].try(:blob)
    return unless blob

    blob.filename = self.class.image_filename(name, blob.filename.extension)
    blob.save! if blob.persisted? && blob.changed? # attached by signed id
  end
end
