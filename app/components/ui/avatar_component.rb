# Real photo when the customer has a Gravatar; a unique identicon otherwise.
class Ui::AvatarComponent < ViewComponent::Base
  SIZES = { sm: [ 24, "size-6" ], md: [ 32, "size-8" ], lg: [ 48, "size-12" ] }.freeze

  def initialize(email, size: :sm)
    @email = email
    @pixels, @classes = SIZES.fetch(size)
  end

  def call
    hash = Digest::MD5.hexdigest(@email.to_s.strip.downcase)
    image_tag "https://www.gravatar.com/avatar/#{hash}?d=identicon&s=#{@pixels * 2}",
      alt: "", width: @pixels, height: @pixels, loading: "lazy",
      class: "#{@classes} shrink-0 rounded-full bg-zinc-100 outline -outline-offset-1 outline-black/10"
  end
end
