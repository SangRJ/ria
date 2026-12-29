%{
  id: "stock.transfer",
  kind: :task,
  title: "Send stock to another branch",
  summary: "Move stock between branches with a transfer.",
  page: "/stock/adjustments",
  module: "stock",
  requires: ["stock.create"],
  keywords: ["send stock to branch", "transfer"],
  questions: ["How do I send stock to another branch?"]
}
---
TRANSFER-STEPS
1. Create a transfer.
