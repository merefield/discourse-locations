# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Category location settings" do
  fab!(:admin)
  fab!(:category, :category_with_definition)

  let(:category_page) { PageObjects::Pages::Category.new }
  let(:form) { PageObjects::Components::FormKit.new(".form-kit") }
  let(:changes_banner) { PageObjects::Components::DFloatingControlBar.new }

  before do
    SiteSetting.location_enabled = true

    sign_in(admin)
  end

  it "lets an admin enable and disable the category's location settings" do
    settings = %w[
      custom_fields.location_enabled
      custom_fields.location_topic_status
      custom_fields.location_map_filter_closed
    ]
    category_page.visit_settings(category)

    settings.each { |name| form.field(name).check }
    changes_banner.click_save
    expect(changes_banner).to be_hidden

    page.refresh
    settings.each { |name| expect(form.field(name)).to be_checked }

    settings.each { |name| form.field(name).uncheck }
    changes_banner.click_save
    expect(changes_banner).to be_hidden

    page.refresh
    settings.each { |name| expect(form.field(name)).to be_unchecked }
  end
end
