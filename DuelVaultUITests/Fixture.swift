enum Fixture {
    /// Made-up collection in the Sorted CSV format (not real user data).
    static let sortedCSV = #"""
"sep=,"
List Type,List Name,Collection,Format,Board,Quantity,Card Name,Set Code,Set Name,Card Number,Condition,Printing,Rarity,Language,Price Bought,Date Bought,Parent List Type,Parent List Name,Current Price (tcgplayer_marketsellprice),List Cover Image,Parent List Cover Image
,,ygo,,,2,Raigeki,TN19,2019 Gold Sarcophagus Tin,TN19-EN010,NearMint,1st Edition,Prismatic Secret Rare,en,2.50,2026-11-20,,,2.50,,
,,ygo,,,1,Monster Reborn,TN19,2019 Gold Sarcophagus Tin,TN19-EN011,NearMint,1st Edition,Prismatic Secret Rare,en,0.80,2026-11-20,,,0.80,,
,,ygo,,,1,Pot of Prosperity,,,,NearMint,1st Edition,,en,,2026-11-20,,,,,
Folder,Staples,ygo,,,3,Ash Blossom & Joyous Spring,MP22,2022 Tin of the Pharaoh's Gods,MP22-EN257,NearMint,1st Edition,Prismatic Secret Rare,en,4.10,2026-11-20,,,4.10,100,
Folder,Staples,ygo,,,2,Infinite Impermanence,MP25,2025 Mega-Pack Tin,MP25-EN032,NearMint,1st Edition,Starlight Rare,en,3.20,2026-11-20,,,3.20,100,
Folder,Staples,ygo,,,2,Called by the Grave,MP19,2019 Gold Sarcophagus Tin Mega Pack,MP19-EN043,NearMint,1st Edition,Prismatic Secret Rare,en,0.90,2026-11-20,,,0.90,100,
Folder,Staples,ygo,,,1,"Maxx ""C""",AP04,Astral Pack Four,AP04-EN002,NearMint,1st Edition,Ultimate Rare,en,6.00,2026-11-20,,,6.00,100,
Folder,Staples,ygo,,,1,Harpie's Feather Duster,MP25,2025 Mega-Pack Tin,MP25-EN016,NearMint,1st Edition,Starlight Rare,en,1.10,2026-11-20,,,1.10,100,
Folder,Staples,ygo,,,1,Effect Veiler,RA01,25th Anniversary Rarity Collection,RA01-DE003,NearMint,1st Edition,Collector's Rare,de,0.70,2026-11-20,,,0.70,100,
Folder,Spellcasters,ygo,,,2,Dark Magician,CT13,2016 Mega-Tins,CT13-EN003,NearMint,1st Edition,Ultra Rare,en,0.50,2026-11-20,,,0.50,100,
Folder,Spellcasters,ygo,,,1,Dark Magician Girl,STAX,2-Player Starter Set,STAX-EN020,NearMint,1st Edition,Common,en,1.50,2026-11-20,,,1.50,100,
Folder,Spellcasters,ygo,,,1,Eternal Soul,DUPO,Duel Power,DUPO-EN052,NearMint,1st Edition,Ultra Rare,en,0.40,2026-11-20,,,0.40,100,
Folder,Spellcasters,ygo,,,1,Magician's Rod,MP17,2017 Mega-Tin Mega Pack,MP17-EN074,NearMint,1st Edition,Super Rare,en,0.30,2026-11-20,,,0.30,100,
Folder,Spellcasters,ygo,,,2,Empire of Endymion,BLGG,Battles of Legend: Glorious Gallery,BLGG-EN043,NearMint,1st Edition,Secret Rare,en,3.21,2026-11-20,,,3.21,100,
Folder,Binder,ygo,,,1,Blue-Eyes White Dragon,CT13,2016 Mega-Tins,CT13-EN008,NearMint,1st Edition,Ultra Rare,en,1.00,2026-11-20,,,1.00,100,
Folder,Binder,ygo,,,1,Accesscode Talker,MP25,2025 Mega-Pack Tin,MP25-EN272,NearMint,1st Edition,Ultra Rare,en,5.00,2026-11-20,,,5.00,100,
Folder,Binder,ygo,,,1,Baronne de Fleur,RA01,25th Anniversary Rarity Collection,RA01-EN034,NearMint,1st Edition,Collector's Rare,en,2.00,2026-11-20,,,2.00,100,
Folder,Binder,ygo,,,1,Lightning Storm,MP22,2022 Tin of the Pharaoh's Gods,MP22-EN253,NearMint,1st Edition,Prismatic Secret Rare,en,0.60,2026-11-20,,,0.60,100,
Deck,Dark Magician Deck,ygo,ygo_advanced,Main Deck,1,Dark Magician,CT13,2016 Mega-Tins,CT13-EN003,NearMint,1st Edition,Ultra Rare,en,0.50,2026-11-20,,,0.50,100,
Deck,Dark Magician Deck,ygo,ygo_advanced,Main Deck,2,Dark Magician,CT13,2016 Mega-Tins,CT13-EN003,NearMint,1st Edition,Ultra Rare,,,,,,1.00,100,
Deck,Dark Magician Deck,ygo,ygo_advanced,Main Deck,1,Magicians' Souls,RA02,25th Anniversary Rarity Collection II,RA02-EN014,NearMint,1st Edition,Collector's Rare,en,1.20,2026-11-20,,,1.20,100,
Deck,Dark Magician Deck,ygo,ygo_advanced,Main Deck,3,Ash Blossom & Joyous Spring,MP22,2022 Tin of the Pharaoh's Gods,MP22-EN257,NearMint,1st Edition,Prismatic Secret Rare,,,,,,1.00,100,
Deck,Dark Magician Deck,ygo,ygo_advanced,Main Deck,2,Illusion of Chaos,RA02,25th Anniversary Rarity Collection II,RA02-EN020,NearMint,1st Edition,Collector's Rare,,,,,,1.00,100,
Deck,Dark Magician Deck,ygo,ygo_advanced,Main Deck,2,Dark Magical Circle,MP17,2017 Mega-Tin Mega Pack,MP17-EN100,NearMint,1st Edition,Secret Rare,,,,,,1.00,100,
Deck,Dark Magician Deck,ygo,ygo_advanced,Main Deck,3,Triple Tactics Talent,MP21,2021 Tin of Ancient Battles,MP21-EN143,NearMint,1st Edition,Ultra Rare,,,,,,1.00,100,
Deck,Dark Magician Deck,ygo,ygo_advanced,Extra Deck,1,Dark Magician the Dragon Knight,GFP2,Ghosts From the Past: The 2nd Haunting,GFP2-EN125,NearMint,1st Edition,Ultra Rare,,,,,,1.00,100,
Deck,Dark Magician Deck,ygo,ygo_advanced,Extra Deck,1,I:P Masquerena,MP20,2020 Tin of Lost Memories Mega Pack,MP20-EN178,NearMint,1st Edition,Prismatic Secret Rare,,,,,,1.00,100,
Deck,Dark Magician Deck,ygo,ygo_advanced,Side Deck,2,Droll & Lock Bird,RA02,25th Anniversary Rarity Collection II,RA02-EN006,NearMint,1st Edition,Collector's Rare,,,,,,1.00,100,
"""#
}
