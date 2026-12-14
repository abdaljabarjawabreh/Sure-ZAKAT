# For pages that only exist once Zakat is switched on in Settings > Preferences.
module ZakatEnabled
  extend ActiveSupport::Concern

  included do
    before_action :require_zakat_enabled!
  end

  class_methods do
    # Pages of an experimental part do not exist while it is switched off.
    def require_zakat_flag(flag, **options)
      before_action(**options) { head :not_found if Current.user.zakat_enabled? && !Current.user.public_send(:"zakat_#{flag}_enabled?") }
    end
  end

  private
    def require_zakat_enabled!
      redirect_to settings_preferences_path unless Current.user.zakat_enabled?
    end
end
