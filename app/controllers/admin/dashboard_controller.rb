module Admin
  class DashboardController < BaseController
    def show
      @stats = Stats.new
    end

    def help = nil
  end
end
