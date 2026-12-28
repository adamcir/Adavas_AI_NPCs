hook.Add("HUDPaint", "AdavaAI.Debug", function()
    local debugAI = GetConVar("adava_ai_debug")
    if not debugAI or not debugAI:GetBool() then return end
    for _, ent in ipairs(ents.FindByClass("adava_ai_base")) do
        local pos = (ent:GetPos() + Vector(0, 0, 85)):ToScreen()
        if pos.visible then
            draw.SimpleTextOutlined(ent:GetNWString("AdavaState"), "DermaDefaultBold",
                pos.x, pos.y, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 1, color_black)
        end
    end
end)
