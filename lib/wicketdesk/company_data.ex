defmodule Wicketdesk.CompanyData do
  @moduledoc """
  All data of one company: a copy to take away, and deleting it for good.

  Only owners may do either, and only with their password.
  """

  import Ecto.Query

  alias Wicketdesk.Accounts.{Roles, Scope, User}
  alias Wicketdesk.Activity.Action
  alias Wicketdesk.Chats.{Chat, Event, Message, Note, Rating}
  alias Wicketdesk.Companies.{Company, Invitation, SavedReply}
  alias Wicketdesk.Repo

  # Few enough to keep in memory while a slow connection takes them.
  @chats_at_once 25

  @doc """
  Everything stored about a company, as pieces of one JSON text.

  Passwords and secret links are left out, including their fingerprints. The
  chats are read a few at a time, so a large company does not fill the
  server's memory. Each chat is as it was at the moment it was read.
  """
  def export(%Scope{company: company, user: %{role: role}}) do
    true = Roles.can_manage_data?(role)
    company = Repo.get!(Company, company.id)

    start = [
      "{",
      field("format", "wicketdesk-1"),
      ",",
      field("exported_at", DateTime.utc_now(:second)),
      ",",
      field("company", company_json(company)),
      ",",
      field("staff", Enum.map(rows(User, company), &staff_json/1)),
      ",",
      field("invitations", Enum.map(rows(Invitation, company), &invitation_json/1)),
      ",",
      field(
        "saved_replies",
        Enum.map(rows(SavedReply, company), &Map.take(&1, [:id, :name, :body]))
      ),
      ",",
      field("activity", Enum.map(rows(Action, company), &action_json/1)),
      ~s(,"chats":[)
    ]

    chats =
      0
      |> Stream.unfold(&next_chats(company, &1))
      |> Stream.with_index()
      |> Stream.map(fn {chats, index} ->
        text = Enum.map_intersperse(chats, ",", &Jason.encode_to_iodata!/1)
        if index == 0, do: text, else: [",", text]
      end)

    Stream.concat([[start], chats, ["]}\n"]])
  end

  defp field(name, value), do: [?", name, ~s(":), Jason.encode_to_iodata!(value)]

  defp rows(schema, company),
    do: Repo.all(from r in schema, where: r.company_id == ^company.id, order_by: r.id)

  defp next_chats(company, last_id) do
    chats =
      Repo.all(
        from c in Chat,
          where: c.company_id == ^company.id and c.id > ^last_id,
          order_by: c.id,
          limit: @chats_at_once
      )

    if chats != [] do
      ids = Enum.map(chats, & &1.id)

      [messages, notes, events, ratings] =
        for {schema, order} <- [{Message, :seq}, {Note, :id}, {Event, :version}, {Rating, :id}] do
          from(r in schema,
            where: r.company_id == ^company.id and r.chat_id in ^ids,
            order_by: ^order
          )
          |> Repo.all()
          |> Enum.group_by(& &1.chat_id)
        end

      json =
        for chat <- chats do
          %{
            id: chat.id,
            customer_name: chat.customer_name,
            customer_contact: chat.customer_contact,
            tags: chat.tags,
            status: chat.status,
            staff_id: chat.agent_id,
            started_at: chat.inserted_at,
            messages: Enum.map(messages[chat.id] || [], &message_json/1),
            notes: Enum.map(notes[chat.id] || [], &note_json/1),
            moves: Enum.map(events[chat.id] || [], &event_json/1),
            ratings: Enum.map(ratings[chat.id] || [], &rating_json/1)
          }
        end

      {json, List.last(ids)}
    end
  end

  defp company_json(company) do
    company
    |> Map.take([:id, :name, :time_zone, :chat_limit, :websites, :hours, :closed_message])
    |> Map.merge(%{chat_page_key: company.chat_key, created_at: company.inserted_at})
  end

  defp staff_json(user) do
    user
    |> Map.take([:id, :name, :email, :role])
    |> Map.merge(%{created_at: user.inserted_at, turned_off_at: user.deactivated_at})
  end

  defp invitation_json(invitation) do
    invitation
    |> Map.take([:email, :role, :invited_by_id, :expires_at, :accepted_at, :cancelled_at])
    |> Map.put(:created_at, invitation.inserted_at)
  end

  defp action_json(action) do
    %{
      staff_id: action.user_id,
      action: action.kind,
      about_staff_id: action.target_id,
      detail: action.detail,
      at: action.inserted_at
    }
  end

  defp message_json(message) do
    %{
      number: message.seq,
      from: message.sender,
      staff_id: message.user_id,
      text: message.body,
      at: message.inserted_at
    }
  end

  defp note_json(note) do
    %{
      after_message: note.after_seq,
      staff_id: note.user_id,
      text: note.body,
      at: note.inserted_at
    }
  end

  defp event_json(event) do
    %{
      move: event.kind,
      staff_id: event.agent_id,
      by_staff_id: event.by_id,
      after_message: event.seq,
      while_closed: event.while_closed,
      at: event.inserted_at
    }
  end

  defp rating_json(rating),
    do: %{
      good: rating.good,
      comment: rating.comment,
      staff_id: rating.user_id,
      at: rating.updated_at
    }

  @doc """
  Deletes a company with everything in it. Call it inside a transaction that
  has locked the company.

  What points at staff goes first. The database would refuse to delete a
  person who still has messages.
  """
  def delete!(%Company{id: id} = company) do
    for schema <- [Chat, Action, Invitation, User],
        do: Repo.delete_all(from(r in schema, where: r.company_id == ^id), timeout: :infinity)

    Repo.delete!(company, timeout: :infinity)
  end
end
