import AppKit

func checkQuickCalculation(_ model:Workbench) {
    let cases = [
        ("3 + (4-2)*6","15"), ("0.1+0.2","0.3"), ("1 / 8","0.125"), ("250 × 15%","37.5"),
        ("1.5 GiB 转 MiB","1536 MiB"),("1GB to MB","1000 MB"),("1小时→秒","3600 s"),
        ("25.4 mm -> in","1 in"), ("-40 °C to °F","-40 °F"), ("32华氏度转摄氏度","0 °C"),
        ("=2.50","2.5"),("（4 + 2）÷ 2","3"), ("2.5公斤转斤","5 斤"), ("1/3","≈ 0.333333333333")
    ]
    for (expr,answer) in cases {
        let actual = QuickCalculation.parse(expr)?.title
        precondition(actual == answer,expr + " got " + (actual ?? "nil"))
    }
    for raw in ["128","20261212","example.org","1 2+3","1/0","sqrt(1)","1km to kg", "1 + (3", "1..5+3","1+","2kB to bit", String(repeating:"(",count:300)] {
        precondition(QuickCalculation.parse(raw) == nil,raw)
    }
    let revision = model.board.changeCount
    model.openCommands()
    model.commandQuery = "2.54cm 转 in"
    precondition(model.board.changeCount == revision && model.commandOpen)
    model.copyCalculation()
    precondition(!model.commandOpen && model.board.string(forType:.string) == "1")
    print("PASS: offline calculator, decimal math, units and command palette copy")
}
