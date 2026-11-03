# Each company's key for its careers website — see Careers::ApiKey. Only a
# SHA-256 digest of the key is kept (the full key is shown once, when it is
# generated), plus its first characters so Settings can tell keys apart.
# Unique, so a digest names exactly one company: the key alone says whose
# openings the website is asking for.
class AddCareersApiKeyToCompanies < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :careers_api_key_digest, :string
    add_column :companies, :careers_api_key_prefix, :string
    add_column :companies, :careers_api_key_created_at, :datetime
    add_column :companies, :careers_api_key_last_used_at, :datetime
    add_index :companies, :careers_api_key_digest, unique: true
  end
end
