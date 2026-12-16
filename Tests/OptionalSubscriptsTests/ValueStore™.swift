//
// github.com/screensailor 2022
//

final class ValueActor™: Hopes {
    
    func test() async throws {
        
        let o = ValueStore("❤️")
        
        let stream = await o.stream(bufferingPolicy: .unbounded)
        
        await o.set(to: "💛")
        await o.set(to: "💚")

        var heard: [String] = []
        for await heart in stream.prefix(3) {
            heard.append(heart)
        }
        hope(heard) == ["❤️", "💛", "💚"]
    }
}
