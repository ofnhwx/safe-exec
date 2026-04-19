# frozen_string_literal: true

command "gh", "api" do
  variant "GET (read-only)" do
    allow "--cache N"
    allow "--jq EXPR"
    allow "--paginate"
    allow "--per-page N"
    allow "--slurp"
    allow "-q", "--silent"
    allow "-t", "--template EXPR"

    positional required: true, value: %r{\A/},
               description: "API path starting with / (e.g. /repos/owner/name)"
  end
end
