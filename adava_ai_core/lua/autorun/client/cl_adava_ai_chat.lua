net.Receive("AdavaAI_ChatMessage", function()
    local name = net.ReadString()
    local speech = net.ReadString()

    chat.AddText(
        Color(144, 238, 144),
        name,
        Color(255, 255, 255),
        ": " .. speech
    )
end)
