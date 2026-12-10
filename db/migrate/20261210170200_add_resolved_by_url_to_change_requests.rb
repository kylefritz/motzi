# The PR or GitHub issue that resolved a request (#544): an agent can't close
# one as done without it, and the person who asked sees the link under the reply.
class AddResolvedByUrlToChangeRequests < ActiveRecord::Migration[8.1]
  def change
    add_column :change_requests, :resolved_by_url, :string
  end
end
