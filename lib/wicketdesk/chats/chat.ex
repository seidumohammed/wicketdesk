defmodule Wicketdesk.Chats.Chat do
  @moduledoc """
  One customer's conversation with a company.

  `last_seq` is the number of the newest message. `waiting_since` is when the
  customer's first unanswered message arrived, or nil if nobody is waiting.

  `status`, `agent` and `version` say who has the chat, and only
  `Wicketdesk.Assignments` changes them. `queued_at` is the chat's place in
  the queue. It is kept while someone has the chat, in case it goes back.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Wicketdesk.Chats.Message

  schema "chats" do
    field :company_id, :id
    field :token_hash, :binary, redact: true
    field :customer_name, :string
    field :customer_contact, :string, redact: true
    field :tags, {:array, :string}, default: []
    field :last_seq, :integer, default: 0
    field :last_message_at, :utc_datetime_usec
    field :waiting_since, :utc_datetime_usec
    field :status, Ecto.Enum, values: [:queued, :assigned, :closed], default: :queued
    field :version, :integer, default: 0
    field :queued_at, :utc_datetime_usec
    belongs_to :agent, Wicketdesk.Accounts.User
    field :preview, :string, virtual: true, redact: true

    timestamps(type: :utc_datetime_usec)
  end

  def changeset(chat, attrs) do
    chat
    |> cast(attrs, [:customer_name])
    |> update_change(:customer_name, &Message.clean/1)
    |> validate_length(:customer_name, max: 80, count: :codepoints)
    |> foreign_key_constraint(:company_id)
    |> contact_changeset(attrs)
  end

  @doc "How to reach the customer elsewhere. They may add it later."
  def contact_changeset(chat, attrs) do
    chat
    |> cast(attrs, [:customer_contact], empty_values: [])
    |> update_change(:customer_contact, &Message.clean/1)
    |> validate_length(:customer_contact, max: 160, count: :codepoints)
  end

  @most_tags 8
  @longest_tag 30

  def longest_tag, do: @longest_tag

  @doc "Adds a tag, in small letters and without repeats."
  def add_tag(chat, text) do
    tag = text |> to_string() |> String.replace("\0", "") |> String.split() |> Enum.join(" ")
    tag = String.downcase(tag)

    cond do
      tag == "" -> {:error, "Write a tag first."}
      String.length(tag) > @longest_tag -> {:error, "A tag has at most #{@longest_tag} letters."}
      tag in chat.tags -> {:ok, chat.tags}
      length(chat.tags) >= @most_tags -> {:error, "A chat has at most #{@most_tags} tags."}
      true -> {:ok, Enum.sort([tag | chat.tags])}
    end
  end

  @doc "The customer's name, or a number if they gave none."
  def label(%__MODULE__{customer_name: nil, id: id}), do: "Customer #{id}"
  def label(%__MODULE__{customer_name: name}), do: name
end
