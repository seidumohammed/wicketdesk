# A busy computer can need more than the usual 100 ms to deliver a message.
ExUnit.start(assert_receive_timeout: 2_000, max_cases: 6)
Ecto.Adapters.SQL.Sandbox.mode(Wicketdesk.Repo, :manual)
