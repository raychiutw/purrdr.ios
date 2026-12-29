/// 只建一次的值,放在 `@State` 裡由 view 自己的 `body` 取用(#1715)。
///
/// `State(wrappedValue: make())` 只留第一個,但 `make()` 每次 view struct 重建都會執行:父層每重算一次就多建一整顆
/// model,而且建立時讀到的可觀察狀態算在父層頭上,被丟掉的 model 之後一變動又讓父層重算。
@MainActor
final class Once<Value> {
    private var value: Value?

    func callAsFunction(_ make: () -> Value) -> Value {
        if let value { return value }
        let made = make()
        value = made
        return made
    }
}
