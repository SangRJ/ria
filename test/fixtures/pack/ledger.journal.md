%{
  id: "ledger.journal",
  kind: :task,
  title: "Post a journal",
  summary: "Record a manual journal entry.",
  page: "/ledger/journals",
  module: "ledger",
  requires: ["ledger.create"],
  keywords: ["journal entry"],
  questions: ["How do I post a journal?"]
}
---
JOURNAL-STEPS
1. Open **Ledger > Journals**.
