//
// github.com/screensailor 2021
//

final class DictionaryStore™: Hopes {
    
    func test_stream() async throws {
        
        let o = [String: String].Store(["heart": "?"])
        
    forloop:
        for await heart in await o.stream("heart") {
            switch heart
            {
            case "?":
                await o.set("heart", to: "❤️")
                
            case "❤️":
                await o.set("heart", to: "💛")
                
            case "💛":
                await o.set("fart",  to: "😱")
                await o.set("heart", to: "💚")
                
            case "💚":
                break forloop
                
            default:
                hope.less("Unexpected: '\(heart as Any)'")
                break forloop
            }
        }
        
		try await hope(that: o.get("heart")) == "💚"
		try await hope(that: o.get("fart")) == "😱"

		await hope(that: o.dictionary.count) == 2
    }
    
    func test_batch() async throws {

        let o = [String: Int].Store()
        let stream = await o.stream("x", bufferingPolicy: .unbounded)
        
        var batch = [String: Int].Store.BatchUpdates()

        batch.set("x", to: 1)
        batch.set("y", to: 1)
        batch.set("x", to: 2)
        batch.set("y", to: 2)
        batch.set("x", to: 3)
        batch.set("y", to: 3)

        try hope(batch.get("x")) == 3

        await o.batch(batch)
        
        var heard: [Int?] = []
        for await x in stream.prefix(2) {
            heard.append(x)
        }
        hope(heard) == [nil, 3]
		
        await hope(that: o.dictionary) == [
            "x": 3,
            "y": 3
        ]
    }

    func test_transaction() async throws {

        let o = [String: Int].Store()
        
        let stream = await o.stream("x", bufferingPolicy: .unbounded)

        await o.transaction { store in
            
            await o.set("x", to: 1)
            await o.set("y", to: 1)

            await o.transaction { store in
                
                await o.set("x", to: 2)
                await o.set("y", to: 2)

                do {
                    try await o.transaction { store in
                        
                        await o.set("z", to: 3)
                        throw [String: Int].Store.Error.nilAt(key: "x")
                    }
                } catch {}
                
                await o.transaction { store in
                    
                    await o.set("x", to: 3)
                    await o.set("y", to: 3)
                }
            }
        }
        
        var heard: [Int?] = []
        for await x in stream.prefix(2) {
            heard.append(x)
        }
        hope(heard) == [nil, 3]
        
        await hope(that: o.dictionary) == ["x": 3, "y": 3]
    }
    
    func test_transaction_level() async throws {
        
        let o = [String: Int].Store()

        await o.transaction { store in
            
            await hope(that: o.transactionLevel) == 1

            await o.transaction { store in

                await hope(that: o.transactionLevel) == 2

                do {
                    try await o.transaction { store in
                        
                        await hope(that: o.transactionLevel) == 3
                        
                        throw [String: Int].Store.Error.nilAt(key: "x")
                    }
                } catch {}
                
                await o.transaction { store in
                    
                    await hope(that: o.transactionLevel) == 3
                }
            }
        }
    }
}
