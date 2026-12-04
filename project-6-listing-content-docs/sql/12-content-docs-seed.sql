-- Project #6 seed: brand rules v1, document policies, listing features + listing agents. Fictional data only.

insert into realty.content_rules (version, rule_key, rule_type, value, max_chars, max_hashtags) values
 (1,'tone','tone','Warm, clear and professional. Simple English a Cebuano family understands. Facts first, no hype. Short sentences.',null,null),
 (1,'style_price','style','Write prices exactly as given, formatted like PHP 5,800,000. Never round, estimate or invent a price.',null,null),
 (1,'style_facts','style','Mention only the bedrooms, floor area, lot area, location and features provided. Do not add amenities, distances or landmarks that are not in the input.',null,null),
 (1,'style_cta','style','End with a call to action to message Lunhaw Realty to book a viewing.',null,null),
 (1,'ban_guaranteed','banned_phrase','guaranteed',null,null),
 (1,'ban_sure_profit','banned_phrase','sure profit',null,null),
 (1,'ban_best_investment','banned_phrase','best investment',null,null),
 (1,'ban_roi','banned_phrase','ROI',null,null),
 (1,'ban_cheapest','banned_phrase','cheapest',null,null),
 (1,'ban_flood_free','banned_phrase','flood-free',null,null),
 (1,'ban_no_down','banned_phrase','no down payment',null,null),
 (1,'ban_perfect_for','banned_phrase','perfect for families of',null,null),
 (1,'ban_exclusive_for','banned_phrase','exclusive for',null,null),
 (1,'req_disclaimer','required_phrase','Price and availability subject to change without prior notice.',null,null),
 (1,'ch_portal','channel','portal_description: 2-3 short paragraphs for a property portal listing',900,0),
 (1,'ch_facebook','channel','facebook_post: friendly Facebook page post with 2-4 emojis max',600,3),
 (1,'ch_facebook_taglish','channel','facebook_post_taglish: same post in natural Cebuano-English (Bisaya) mix',600,3),
 (1,'ch_instagram','channel','instagram_caption: short caption, hashtags go in the hashtags array not in the caption',400,8),
 (1,'ch_flyer_headline','channel','flyer_headline: max 8 words, no price',60,0),
 (1,'ch_flyer_bullet','channel','flyer_bullets: exactly 3 bullets, each max 60 characters, facts only',60,0),
 (1,'ch_chat','channel','chat_blurb: one or two sentences for Messenger/Viber replies',220,0)
on conflict (version, rule_key) do nothing;

insert into realty.app_settings (key, value, description) values
 ('offer_lowball_pct',      '-10',  'Flag an offer more than 10% below list price'),
 ('offer_above_list_pct',   '5',    'Flag an offer more than 5% above list price (possible typo)'),
 ('reservation_fee_band',   '{"condo":[20000,50000],"house_lot":[10000,50000],"lot":[10000,30000],"rental":[0,0]}', 'Allowed reservation fee range per property type, PHP'),
 ('min_field_confidence',   '0.75', 'Fields below this confidence are highlighted for the reviewer'),
 ('max_content_revisions',  '2',    'Broker "Request changes" rounds before a human writes it'),
 ('approval_timeout_min',   '30',   'Telegram approval wait (test value; production 1440)')
on conflict (key) do nothing;

-- Listing agents + features (the only amenities AI may mention)
update realty.listings l set agent_id = v.agent_id, features = v.features
from (values
 ('LR-CDO-011','AG-01', array['furnished','near IT Park offices','5% down payment option']),
 ('LR-CDO-014','AG-01', array['balcony','city view','swimming pool','gym']),
 ('LR-CDO-019','AG-01', array['corner unit','1 parking slot','ready for occupancy']),
 ('LR-HL-021', 'AG-02', array['gated subdivision','2 toilet and bath','carport']),
 ('LR-HL-022', 'AG-02', array['Pag-IBIG accredited','near the national highway']),
 ('LR-HL-027', 'AG-03', array['corner lot','2-car garage','garden']),
 ('LR-HL-031', 'AG-03', array['sea view','solar-ready roof']),
 ('LR-LOT-041','AG-03', array['flat lot','clean title','road access']),
 ('LR-LOT-044','AG-03', array['corner lot','near the coast']),
 ('LR-RNT-051','AG-04', array['furnished','minimum 6 months lease']),
 ('LR-RNT-053','AG-04', array['pet-friendly','near malls']),
 ('LR-RNT-058','AG-04', array['near the airport'])
) as v(code, agent_id, features)
where l.listing_code = v.code;
