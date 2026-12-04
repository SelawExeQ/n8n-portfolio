-- Fictional seed data for Lunhaw Realty (Cebu). No real people, developers or properties.

insert into realty.agents (agent_id, full_name, specialties, areas) values
 ('AG-01','Paolo Reyes', array['condo'],               array['it park','lahug','banilad','cebu business park']),
 ('AG-02','Rica Mendoza', array['house_lot'],          array['talisay','minglanilla','naga']),
 ('AG-03','Jun Villanueva', array['lot','house_lot'],  array['liloan','consolacion','compostela','cordova']),
 ('AG-04','Abby Santos', array['rental','condo','house_lot','lot'], array['mandaue','mactan','lapu-lapu','it park'])
on conflict (agent_id) do nothing;

insert into realty.listings (listing_code,title,property_type,area,city,price_php,monthly_rent_php,bedrooms,floor_area_sqm,lot_area_sqm,pagibig_ok,status,highlights) values
 ('LR-CDO-011','Studio unit near IT Park (fictional)','condo','it park','Cebu City',3200000,null,0,24,null,true,'available','Walking distance to offices; furnished; 5% down payment option'),
 ('LR-CDO-014','1-bedroom with balcony, Lahug (fictional)','condo','lahug','Cebu City',5800000,null,1,38,null,true,'available','City view; pool and gym; near JY Square area'),
 ('LR-CDO-019','2-bedroom corner unit, Cebu Business Park (fictional)','condo','cebu business park','Cebu City',9500000,null,2,62,null,false,'available','Corner unit; 1 parking slot; ready for occupancy'),
 ('LR-HL-021','3-bedroom townhouse, Talisay (fictional)','house_lot','talisay','Talisay City',4500000,null,3,72,60,true,'available','Gated subdivision; 15 min to SRP'),
 ('LR-HL-022','2-bedroom starter home, Minglanilla (fictional)','house_lot','minglanilla','Minglanilla',3100000,null,2,48,54,true,'available','Pag-IBIG accredited; near the national highway'),
 ('LR-HL-027','4-bedroom house with garden, Consolacion (fictional)','house_lot','consolacion','Consolacion',6800000,null,4,140,180,false,'available','Corner lot; 2-car garage'),
 ('LR-HL-031','Modern 4-bedroom house, Liloan (fictional)','house_lot','liloan','Liloan',12500000,null,4,220,300,false,'available','Sea view; solar-ready roof'),
 ('LR-LOT-041','Residential lot, Compostela (fictional)','lot','compostela','Compostela',1800000,null,null,null,150,false,'available','Flat lot; clean title; road access'),
 ('LR-LOT-044','Corner lot near the coast, Cordova (fictional)','lot','cordova','Cordova',4200000,null,null,null,240,false,'available','Good for a beach house or investment'),
 ('LR-RNT-051','Furnished studio for rent, IT Park (fictional)','rental','it park','Cebu City',null,18000,0,24,null,false,'available','Minimum 6 months; 1 month advance + 2 months deposit'),
 ('LR-RNT-053','2-bedroom condo for rent, Mandaue (fictional)','rental','mandaue','Mandaue City',null,28000,2,55,null,false,'available','Near malls; pet-friendly'),
 ('LR-RNT-058','3-bedroom house for rent, Mactan (fictional)','rental','mactan','Lapu-Lapu City',null,35000,3,110,150,false,'reserved','Near the airport; reserved until 31 Dec')
on conflict (listing_code) do nothing;

-- Scoring model v1 (see section 5.1). Tier thresholds are rules too.
insert into realty.scoring_rules (rule_key,version,group_name,description,points) values
 ('timeline_0_30',1,'intent','Wants to buy/rent within 30 days',20),
 ('timeline_1_3',1,'intent','Timeline 1–3 months',12),
 ('timeline_3_6',1,'intent','Timeline 3–6 months',6),
 ('wants_viewing',1,'intent','Asked for a viewing or a call',15),
 ('financing_cash',1,'fit','Cash buyer',15),
 ('financing_preapproved',1,'fit','Bank loan already pre-approved',12),
 ('financing_bank_or_pagibig',1,'fit','Plans bank or Pag-IBIG financing (not yet approved)',6),
 ('budget_match',1,'fit','Budget within ±15% of the listing price or area band',15),
 ('budget_stated_mismatch',1,'fit','Budget stated but outside the range',5),
 ('valid_ph_mobile',1,'contact','Valid PH mobile number',8),
 ('email_mx_ok',1,'contact','Email domain can receive mail (MX record)',5),
 ('full_name',1,'contact','First and last name given',2),
 ('repeat_inquiry',1,'history','Asked before (merged lead)',5),
 ('source_referral',1,'source','Came from a referral',5),
 ('source_website',1,'source','Came from the website form',4),
 ('source_portal_email',1,'source','Came from a property portal email',3),
 ('source_facebook_ad',1,'source','Came from a Facebook lead ad',2),
 ('penalty_disposable_email',1,'penalty','Disposable email domain',-10),
 ('eng_view_listing',1,'engagement','Clicked a listing link',5),
 ('eng_book_viewing',1,'engagement','Clicked "book a viewing"',20),
 ('eng_reply',1,'engagement','Replied to an email',10),
 ('tier_hot_min',1,'tier','Minimum score for Hot',70),
 ('tier_warm_min',1,'tier','Minimum score for Warm',40)
on conflict (rule_key, version) do nothing;

insert into realty.nurture_sequences (sequence_key,step_no,delay_days,subject_template,body_template,include_listings) values
 ('warm_v1',1,2,'{{first_name}}, homes that match what you asked for',
  E'Hi {{first_name}},\n\nThanks again for your inquiry. Based on your budget and preferred area, these listings may fit:\n\n{{listings_block}}\n\nIf one looks right, tap "Book a viewing" and {{agent_name}} will contact you.\n\n{{links_block}}',true),
 ('warm_v1',2,5,'A quick guide: Pag-IBIG vs bank financing',
  E'Hi {{first_name}},\n\nMany of our buyers ask how Pag-IBIG and bank loans compare. {{agent_name}} can walk you through the requirements for your budget. Here are listings that accept Pag-IBIG or bank financing:\n\n{{listings_block}}\n\n{{links_block}}',true),
 ('warm_v1',3,10,'Still looking, {{first_name}}?',
  E'Hi {{first_name}},\n\nJust checking in. If your plans changed, tap "Not interested" and we will stop these emails. If you are still looking, here is what is new:\n\n{{listings_block}}\n\n{{links_block}}',true),
 ('cold_v1',1,3,'{{first_name}}, a few homes to keep in mind',
  E'Hi {{first_name}},\n\nNo rush. Here are a few listings in the area you mentioned, so you have an idea of prices:\n\n{{listings_block}}\n\n{{links_block}}',true),
 ('cold_v1',2,14,'Cebu property update for {{first_name}}',
  E'Hi {{first_name}},\n\nHere is this month''s short update from Lunhaw Realty with listings near your budget:\n\n{{listings_block}}\n\n{{links_block}}',true),
 ('cold_v1',3,30,'Should we keep you on our list?',
  E'Hi {{first_name}},\n\nWe only want to email people who find this useful. Tap "Not interested" to stop, or "Book a viewing" when you are ready.\n\n{{links_block}}',false)
on conflict (sequence_key, step_no) do nothing;
