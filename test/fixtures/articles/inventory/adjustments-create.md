%{
  id: "inventory.adjustments.create",
  kind: :task,
  title: "Record a stock adjustment",
  summary: "Increase or decrease stock on hand, with a reason.",
  page: "/inventory/adjustments",
  module: "inventory",
  requires: ["inventory.create", "inventory.full"],
  keywords: ["write off", "damaged stock"],
  questions: ["How do I write off damaged stock?"],
  related: ["sod"]
}
---
1. Open **Inventory → Adjustments & Counts**.
2. Click **New adjustment**.
