%{
  id: "stock.count",
  kind: :task,
  title: "Enter counted quantities",
  summary: "Type what you counted on a stock count.",
  page: "/stock/counts/:id",
  module: "stock",
  requires: ["stock.create"],
  keywords: ["stock take", "counted quantity"],
  questions: ["How do I enter what I counted?"]
}
---
COUNT-STEPS
1. Open the count.
