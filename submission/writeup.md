# Zekra — A Digital Life Story Book for Alzheimer's, Running Entirely On-Device

*Gemma 4 + a family knowledge graph + on-device face recognition on a Pixel 9 Pro. No cloud. Photos never leave the phone.*

*Submitted to the **Impact Track — Health & Sciences**, and eligible for the **Special Technology Tracks for LiteRT and Unsloth**.*

---

## Why we built this

We have seen firsthand the damage Alzheimer's causes to a person, and how poorly equipped and unprepared we were when our grandmother went through it. We didn't know how to talk to her without making her feel tested. We didn't know how to keep her connected to us when names and faces kept slipping away. My sister and I built Zekra because of that, an app to accompany people through it in a way we wish we'd had.

We are far from alone. 57 million people live with dementia worldwide ([WHO, 2023](https://www.who.int/news-room/fact-sheets/detail/dementia)). For Alzheimer's specifically, recognition fails before recall: a grandmother sees her grandson's face and feels something familiar but the name and the story are just gone. The instinct is to ask "do you remember him?" and every dementia-care authority will tell you that's exactly the wrong thing to do. The DAWN Method puts it bluntly: it is "the same as asking someone who is deaf to hear" ([DAWN](https://thedawnmethod.com/dementia-and-not-recognizing-spouse-or-family/)). Tom Kitwood called it "malignant social psychology" in *Dementia Reconsidered* (1997), because you are setting someone up to fail and feel ashamed of it.

Zekra does the opposite: **never quiz, just tell.**

## What Zekra does

A caregiver builds up a picture of the family on the phone: who everyone is, how they're related, the photos that matter, the stories worth keeping. The patient lifts the phone, points the camera at whoever's in front of them, and Zekra just tells them:

> *"This is your grandson Ahmad. Last summer you took him to the park and he laughed at the ducks."*

That's the heart of the app. You point the camera at someone and instead of being asked if you remember them, you're just told about them, not just their name but a moment, something that still feels familiar. The recognition doesn't have to come from a test.

Everything runs on the phone, no backend, no cloud, no account. When the patient points the camera at a face, ArcFace turns it into a 512-dimensional fingerprint and matches it against the family graph with vector search. If there's a confident match, Gemma 4 puts together a warm sentence the patient hears out loud. The relationship label, "your grandson", "your daughter-in-law", isn't stored anywhere — the graph keeps only atomic edges: parent, spouse, sibling, and everything else is derived at the moment it's needed, so blended families, second marriages, and adoptions just work.

**Patient mode** is always visible: large fonts, warm colours, two tabs, one big talk button. **Caregiver mode** lives behind a long press and a PIN. Leave it alone for a few minutes and the phone quietly slides back to patient mode.

Everything Zekra says is spoken out loud, and the patient can speak back instead of type. The main features:

- **Who's with me?** — point the camera at someone, hear who they are and a shared memory
- **Today** — medications due, reminders, and upcoming appointments at a glance
- **Stories** — a browsable family album of photos and moments the caregiver has added
- **Reminders** — set and tracked by voice ("remind me to call Nadia at 5")
- **Medications** — dose logging and overdue alerts
- **Notes** — "the keys are on the counter, remember that"
- **Orientation** — helps when the patient feels lost or unsure where they are
- **Help** — escalates to the caregiver when distress is detected

## Fine-Tuning the Face Embedder

We built on top of ArcFace but needed it to handle things the base model struggled with: relatives who look similar, photos spanning decades, a lot of side-face shots. We trained on 68,000 images across 8,651 identities from six datasets: [FG-NET](http://yanweifu.github.io/FG_NET_data/) (cross-age), [Families in the Wild](https://web.northeastern.edu/smilelab/fiw/) (kinship hard-negatives), [CFP-FP](http://www.cfpw.io/) and [CPLFW](http://www.whdeng.cn/CPLFW/index.html) (frontal-vs-profile), and [RMFRD](https://github.com/X-zhangyang/Real-World-Masked-Face-Dataset) and [MLFW](http://whdeng.cn/MLFW/index.html) (masked faces). After a few failed runs with contrastive loss, switching to CosFace classification loss fixed it: 95.5% verification accuracy at cos≥0.40 versus 75.1% for the stock model, 2.8× separation, and the model itself down to 83 MB fp16 from ~166 MB fp32. It still confuses very similar-looking family members in older photos, my sister and I noticed this ourselves, and to be fair so does Google Photos and Apple's. In practice we expect caregivers to upload enough photos across different ages to minimize the risk.

The same embeddings make photo uploads easier too. When a caregiver imports a batch of family photos, Zekra runs DBSCAN to group faces it thinks are the same person across different shots. Two faces from the same photo get forced apart so siblings standing next to each other never end up in the same cluster. Clusters from photos taken years apart get a small boost since they might be the same person at different ages, and each shared photo subtracts from the score. The caregiver confirms or corrects the groupings before assigning names.

## Fine-Tuning with Unsloth

For Gemma 4, we used E2B with twelve tools: identify a face, look someone up, check medication, set a reminder, orient the patient, answer a question. A router rather than a free agent loop, because the model is much more trustworthy when you're not asking it to reason freely.

The Gemma fine-tune took most of our time and we wanted to give up more than once. We weren't willing to ship something that might quiz someone or say something cold, and on top of that the model was unreliable on the two tool calls that can never go wrong: recognizing distress and knowing who's in front of you. So we added pre-routers for both that run before the model sees anything. The distress signal is from [Al-Mosaiwi & Johnstone](https://doi.org/10.1177/2167702617747074) (Clinical Psychological Science, 2018): absolutist words ("always", "never", "nothing") co-occurring with negation and first-person pronouns are a clinical marker for anxiety and distress. If that fires, `get_help` runs. If the patient is pointing the camera at someone, it goes straight to face recognition. The model only picks tools for everything else.

For training data, templates were out, the model just learns the template. So we ran nine or ten Flutter instances in parallel on an M4 MacBook, Claude playing the patient and Gemma playing the companion. A macOS bug in flutter_gemma nearly blocked the whole thing until 0.15.1 landed a few days before the deadline. We ended up with 3,198 turns across nineteen waves, LLM-judged on every batch. We also tried ORPO post-training to fix the remaining tone issues but didn't get good results in time, so that's still next.

## Getting it fully offline with Google AI Edge

LiteRT and flutter_gemma ran on the Pixel 9 Pro for inference, and on an M4 MacBook for the corpus generation, the same stack on both.

Getting a fine-tuned bundle onto the device is harder than it looks, there's no supported path, the vision tower, sentinels, metadata, and GPU delegation all need to be put together by hand. We spent weeks on dead ends, and wi8 was the quantization that kept quality while actually loading on the GPU. The full story is on [our blog](https://zekra.live/#blog), and the working export notebook is on Kaggle: [Fine-Tuned Gemma 4 on Mobile — LiteRT Solution](https://www.kaggle.com/code/aelhajj/fine-tuned-gemma-4-on-mobile-lite-rt-solution/notebook).

## Why this is safe

Sharing memories rather than quizzing is one of the better-evidenced non-pharmacological approaches for dementia. A Cochrane review ([Woods et al., 2018](https://www.cochranelibrary.com/cdsr/doi/10.1002/14651858.CD001120.pub3/full)) across 22 randomized controlled trials found consistent small benefits to cognition, communication, and mood, with no adverse effects. A 2025 paper ([DEMENTIA-PLAN](https://arxiv.org/html/2503.20950v1)) found that pairing a knowledge graph with a language model raised empathy scores in care interactions from 7.56 to 8.40 out of 10.

We followed AbilityNet's guidance for dementia design closely. Large text and large tap targets throughout. No settings page on the patient side, no menus to navigate, no carousels or auto-advancing content — every extra destination is a recall burden. There is nothing on the patient side that can be accidentally broken. The caregiver PIN is only reachable via a long press, invisible to a confused patient. If left alone, the phone returns to patient mode on its own. The patient side has no authentication at all. Every reply is read aloud, and the patient can speak instead of type at every step. Photos never leave the device.

## What's next

- More training data and properly finishing the ORPO post-training we started but ran out of time on.
- Voice interaction on every screen, not just chat.
- Calendar sync so caregiver-set reminders show up in patient view.

## Dedication

*Zekra means **memento** in Arabic. For our grandmother, and one day perhaps for ourselves.*
