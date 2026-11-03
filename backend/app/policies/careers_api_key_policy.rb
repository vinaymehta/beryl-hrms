# Settings → Careers API: the key the company's careers website uses. Held by
# whoever runs Job Administration, since the key publishes exactly what that
# page manages. Authorized against the current company itself.
class CareersApiKeyPolicy < ApplicationPolicy
  def show? = permission?("job_openings.manage")
  def create? = show?
  def destroy? = show?
end
