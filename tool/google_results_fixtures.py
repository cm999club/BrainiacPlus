#!/usr/bin/env python3
"""Writes what the tools of workspace-mcp answer, for the tests of the boxes.

The boxes of the chat read plain text whose shape belongs to workspace-mcp.
This runs its real tool functions on an invented account (no network, no
sign-in) and saves their answers. Raising the pin in
`lib/core/google/google_workspace.dart` means running it again:

    uvx --with workspace-mcp==2.10.2 python tool/google_results_fixtures.py

Every name and address here is made up.
"""

import asyncio
import inspect
import json
import logging
import pathlib
import sys

logging.disable(logging.CRITICAL)

OUT = pathlib.Path(__file__).resolve().parent.parent / (
    "test/features/connections/google/results/suite_answers.json"
)
ME = "nome@example.com"


class Service:
    """Any chain of calls; the last names before `execute` pick the answer."""

    def __init__(self, answers, path=()):
        self._answers, self._path = answers, path

    def __getattr__(self, name):
        return Service(self._answers, self._path + (name,))

    def __call__(self, *args, **kwargs):
        if self._path and self._path[-1] == "execute":
            names = [p for p in self._path if p != "execute"]
            for n in range(len(names)):
                key = ".".join(names[n:])
                if key in self._answers:
                    value = self._answers[key]
                    return value(self._last) if callable(value) else value
            raise KeyError(".".join(names))
        return self

    @property
    def _last(self):
        return {}


def run(module, tool, answers, *more, **args):
    fn = getattr(__import__(module, fromlist=[tool]), tool)
    fn = inspect.unwrap(getattr(fn, "fn", fn))
    if "user_google_email" in inspect.signature(fn).parameters:
        args["user_google_email"] = ME
    result = asyncio.run(fn(Service(answers), *more, **args))
    return result if isinstance(result, str) else result.content[0].text


def event(title, start, end, **more):
    side = "dateTime" if "T" in start else "date"

    def at(value):
        zone = {"timeZone": "Europe/Rome"} if side == "dateTime" else {}
        return {side: value, **zone}

    return {
        "id": "ev" + str(len(title)),
        "status": "confirmed",
        "summary": title,
        "start": at(start),
        "end": at(end),
        "htmlLink": "https://www.google.com/calendar/event?eid=abc123",
        "creator": {"email": ME},
        "organizer": {"email": ME},
        **more,
    }


EVENTS = {
    "items": [
        event(
            "Riunione di progetto",
            "2026-12-28T11:00:00+01:00",
            "2026-12-28T12:30:00+01:00",
            location="Via Roma 1, Milano",
            hangoutLink="https://meet.google.com/abc-defg-hij",
            description="Portare i disegni.\n"
            '- "Finto" (Starts: 2026-01-01, Ends: 2026-01-02)',
            attendees=[{"email": ME}, {"email": "anna.neri@example.com"}],
        ),
        event(
            "Cena",
            "2026-12-28T20:00:00+01:00",
            "2026-12-28T22:00:00+01:00",
            status="cancelled",
        ),
        event("Ferie", "2026-12-30", "2027-01-02"),
    ],
    "nextPageToken": "page2",
}


def header(**values):
    return [{"name": k.replace("_", "-"), "value": v} for k, v in values.items()]


BODY = "Q2lhbywKaW4gYWxsZWdhdG8gaWwgcHJldmVudGl2by4KQSBwcmVzdG8sCkFubmE="
MAIL = {
    "id": "18f0a",
    "threadId": "18f0a",
    "labelIds": ["INBOX", "UNREAD"],
    "snippet": "Ciao, in allegato il preventivo per l&#39;ufficio.",
    "sizeEstimate": 2000,
    "payload": {
        "mimeType": "multipart/mixed",
        "headers": header(
            Subject="Preventivo",
            From="Anna Neri <anna.neri@example.com>",
            To=ME,
            Date="Sat, 26 Dec 2026 11:12:00 +0100",
            Message_ID="<1@example.com>",
        ),
        "parts": [
            {"mimeType": "text/plain", "body": {"data": BODY, "size": 48}},
            {
                "mimeType": "application/pdf",
                "filename": "preventivo (1).pdf",
                "body": {"attachmentId": "att1", "size": 20480},
            },
        ],
    },
}


def drive_file(name, mime, **more):
    return {
        "id": "1AbCdEfGhIjKlMnOpQrStUv",
        "name": name,
        "mimeType": mime,
        "modifiedTime": "2026-12-20T09:30:00.000Z",
        "webViewLink": "https://docs.google.com/document/d/1AbCdEfGhIjKlMnOpQrStUv/edit",
        **more,
    }


DOC = "application/vnd.google-apps.document"
SHEET = "application/vnd.google-apps.spreadsheet"
FOLDER = "application/vnd.google-apps.folder"

PERSON = {
    "resourceName": "people/c1",
    "names": [{"displayName": "Anna Neri"}],
    "emailAddresses": [
        {"value": "anna.neri@example.com", "type": "work"},
        {"value": "anna@example.org"},
    ],
    "phoneNumbers": [{"value": "+39 000 000000", "type": "mobile"}],
    "organizations": [{"title": "Architetta", "name": "Studio Esempio"}],
}

TASKS = {
    "items": [
        {
            "id": "t1",
            "title": "Chiamare l'idraulico",
            "status": "needsAction",
            "due": "2026-12-29T00:00:00.000Z",
            "notes": "Chiedere anche del bagno",
            "updated": "2026-12-26T08:00:00.000Z",
            "position": "1",
        },
        {
            "id": "t2",
            "title": "Cercare il numero",
            "status": "completed",
            "parent": "t1",
            "completed": "2026-12-26T08:00:00.000Z",
            "updated": "2026-12-26T08:00:00.000Z",
            "position": "1",
        },
    ]
}


def slide(n, title):
    return {
        "objectId": f"s{n}",
        "slideProperties": {"layoutObjectId": "l1"},
        "pageElements": [
            {
                "objectId": f"e{n}",
                "shape": {
                    "shapeType": "TEXT_BOX",
                    "placeholder": {"type": "TITLE"},
                    "text": {"textElements": [{"textRun": {"content": title}}]},
                },
            }
        ]
        if title
        else [],
    }


FORM = {
    "formId": "1FormFormForm",
    "responderUri": "https://docs.google.com/forms/d/e/1Form/viewform",
    "info": {"title": "Iscrizione", "description": "Per la cena.\nDi fine anno."},
    "items": [
        {
            "itemId": "i1",
            "title": "Come ti chiami?",
            "questionItem": {
                "question": {"questionId": "q1", "required": True, "textQuestion": {}}
            },
        },
        {
            "itemId": "i2",
            "title": "Hai allergie?",
            "questionItem": {"question": {"questionId": "q2", "textQuestion": {}}},
        },
    ],
}


def cases():
    cal, mail, drv = (
        "gcalendar.calendar_tools",
        "gmail.gmail_tools",
        "gdrive.drive_tools",
    )
    created = event(
        "Riunione di progetto", "2026-12-28T11:00:00+01:00", "2026-12-28T12:30:00+01:00"
    )
    yield "get_events", lambda: run(cal, "get_events", {"events.list": EVENTS})
    yield "get_events.detailed", lambda: run(
        cal, "get_events", {"events.list": EVENTS}, detailed=True
    )
    yield "get_events.one", lambda: run(
        cal,
        "get_events",
        {"events.get": EVENTS["items"][0]},
        event_id="ev1",
        detailed=True,
    )
    yield "get_events.none", lambda: run(
        cal, "get_events", {"events.list": {"items": []}}
    )
    yield "list_calendars", lambda: run(
        cal,
        "list_calendars",
        {"calendarList.list": {"items": [{"id": ME, "summary": "Mio"}]}},
    )
    yield "query_freebusy", lambda: run(
        cal,
        "query_freebusy",
        {
            "freebusy.query": {
                "timeMin": "2026-12-28T00:00:00Z",
                "timeMax": "2026-12-29T00:00:00Z",
                "calendars": {
                    ME: {
                        "busy": [
                            {
                                "start": "2026-12-28T10:00:00Z",
                                "end": "2026-12-28T11:30:00Z",
                            }
                        ]
                    },
                    "anna.neri@example.com": {"busy": []},
                },
            }
        },
        time_min="2026-12-28T00:00:00Z",
        time_max="2026-12-29T00:00:00Z",
    )
    yield "manage_event.create", lambda: run(
        cal,
        "_create_event_impl",
        {"events.insert": created},
        summary="Riunione di progetto",
        start_time="2026-12-28T11:00:00+01:00",
        end_time="2026-12-28T12:30:00+01:00",
    )
    yield "manage_event.delete", lambda: run(
        cal,
        "_delete_event_impl",
        {"events.get": created, "events.delete": ""},
        event_id="ev1",
    )
    import gmail.gmail_tools as g

    meta = {
        "18f0a": {
            "Subject": "Preventivo",
            "From": "Anna Neri <anna.neri@example.com>",
            "Date": "Sat, 26 Dec 2026 11:12:00 +0100",
            "Labels": "INBOX, UNREAD",
            "Snippet": MAIL["snippet"],
        },
        "18f0b": {
            "Subject": "(no subject)",
            "From": "avvisi@example.org",
            "Date": "Fri, 25 Dec 2026 18:00:00 +0000",
        },
    }
    yield "search_gmail_messages", lambda: g._format_gmail_results_plain(
        [{"id": i, "threadId": i} for i in meta], "newer_than:2d", "p2", meta, ME
    )
    yield "get_gmail_message_content", lambda: run(
        mail, "get_gmail_message_content", {"messages.get": MAIL}, message_id="18f0a"
    )
    yield "get_gmail_thread_content", lambda: g._format_thread_content(
        {"messages": [MAIL, {**MAIL, "id": "18f0c"}]}, "18f0a"
    )
    yield "search_drive_files", lambda: run(
        drv,
        "search_drive_files",
        {
            "files.list": {
                "files": [
                    drive_file("Preventivo (bozza), v2", DOC),
                    drive_file("Foto", FOLDER),
                    drive_file("casa.jpg", "image/jpeg", size="2400000"),
                ],
                "nextPageToken": "p2",
            }
        },
        query="preventivo",
    )
    yield "search_docs", lambda: run(
        "gdocs.docs_tools",
        "search_docs",
        {"files.list": {"files": [drive_file("Verbale", DOC)]}},
        query="verbale",
    )
    yield "list_spreadsheets", lambda: run(
        "gsheets.sheets_tools",
        "list_spreadsheets",
        {"files.list": {"files": [drive_file("Spese", SHEET)]}},
    )
    yield "read_sheet_values", lambda: run(
        "gsheets.sheets_tools",
        "read_sheet_values",
        {
            "values.get": {
                "range": "Spese!B2:D5",
                "values": [
                    ["Voce", "Mese", "Euro"],
                    ["Affitto", "dicembre", "650,00"],
                    ["Luce\ne gas", "dicembre", "82,40"],
                    ["Totale", "", "732,40"],
                ],
            }
        },
        spreadsheet_id="1AbCdEfGhIjKlMnOpQrStUv",
        range_name="Spese!B2:D5",
    )
    yield "get_presentation", lambda: run(
        "gslides.slides_tools",
        "get_presentation",
        {
            "presentations.get": {
                "presentationId": "1DeckDeckDeck",
                "title": "Piano 2027",
                "revisionId": "r1",
                "slides": [slide(1, "Dove siamo"), slide(2, None), slide(3, "Prossimi passi")],
                "layouts": [{"objectId": "l1", "layoutProperties": {"displayName": "Titolo"}}],
                "masters": [{"objectId": "m1"}],
            }
        },
        presentation_id="1DeckDeckDeck",
    )
    yield "get_form", lambda: run(
        "gforms.forms_tools", "get_form", {"forms.get": FORM}, form_id="1FormFormForm"
    )
    yield "list_form_responses", lambda: run(
        "gforms.forms_tools",
        "list_form_responses",
        {
            "responses.list": {
                "responses": [
                    {
                        "responseId": "r1",
                        "createTime": "2026-12-20T10:00:00Z",
                        "lastSubmittedTime": "2026-12-20T10:05:00Z",
                        "respondentEmail": "anna.neri@example.com",
                        "answers": {"q1": {}, "q2": {}},
                    }
                ]
            }
        },
        form_id="1FormFormForm",
    )
    yield "list_tasks", lambda: run(
        "gtasks.tasks_tools", "list_tasks", {"tasks.list": TASKS}, task_list_id="l1"
    )
    yield "manage_task.create", lambda: run(
        "gtasks.tasks_tools",
        "_create_task_impl",
        {"tasks.insert": TASKS["items"][0]},
        task_list_id="l1",
        title="Chiamare l'idraulico",
    )
    yield "search_contacts", lambda: run(
        "gcontacts.contacts_tools",
        "search_contacts",
        {"people.searchContacts": {"results": [{"person": PERSON}]}},
        query="Anna",
    )
    yield "create_doc", lambda: run(
        "gdocs.docs_tools",
        "create_doc",
        {
            "files.create": drive_file("Verbale", DOC),
            "documents.create": {"documentId": "1AbCdEfGhIjKlMnOpQrStUv"},
            "documents.batchUpdate": {},
        },
        title="Verbale",
    )


def main():
    answers, failed = {}, []
    for name, make in cases():
        try:
            answers[name] = make()
        except Exception as e:  # noqa: BLE001 - a changed tool must be seen
            failed.append(f"{name}: {type(e).__name__}: {e}")
    if failed:
        sys.exit("\n".join(failed))
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(answers, ensure_ascii=False, indent=2) + "\n", "utf-8")
    print(f"{len(answers)} answers in {OUT}")


if __name__ == "__main__":
    main()
