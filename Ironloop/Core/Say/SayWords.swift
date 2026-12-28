import Foundation

/// The words `SayTaken` understands. Nothing here says what is forbidden: a word that isn't in one of
/// these lists isn't understood, and then the medicine is asked about. So a missing word costs one tap.
/// Before adding one, think of it as a person ("Rose", "Honey", "Laddu"), as a doubt and as a taking
/// back; if it can be any of those, leave it out.
enum SayWords {
    static func set(_ s: String) -> Set<String> { Set(s.split(whereSeparator: \.isWhitespace).map { SayMatch.tokens(String($0)).joined() }) }

    // MARK: You

    static let I = set("i ive im maine mene main mai मैंने मैने")
    static let mine = set("my meri mera mere apni apna apne मेरी मेरा मेरे अपनी अपना अपने")

    // MARK: Medicines

    static let every = set("meds medicine medicines medication medications dawa dawai dava davai dawaiya dawaiyan dawaiyaan davaiyan goliyan goliya goliyaan pills tablets capsules दवा दवाई दवाइयाँ दवाइयां दवाएँ दवाएं दवाईयां गोलियाँ गोलियां")
    static let one = set("med pill tablet capsule goli dose गोली")
    static let kinds = set("tablet tablets tab tabs capsule capsules cap caps pill pills goli goliyan goliya dose doses drops syrup sachet supplement supplements medicine meds dawa dawai गोली दवा दवाई")

    // MARK: Verbs

    static let took = set("took had popped swallowed gulped downed taken")
    /// These end a Hindi clause: "vitamin d le li".
    static let li = set("li liya lee khayi khai khaya khaye khali leli leliya ली लीं लिया खाई खाईं खायी खाया खाए")
    /// These alone say "took" and "bought" alike: "dawai li", "sabzi li", and "dawai le li" too ("got"). Only
    /// "kha" and "pi" before them are about taking for certain.
    static let bareLi = set("li liya lee leli leliya ली लीं लिया")
    static let clearHelpers = set("kha pi pee खा पी")
    /// Where something is bought: a sentence with one of these may be about buying what it names.
    static let shopping = set("""
        market bazaar bazar shopping shop shops store mall grocery groceries chemist pharmacy bought buy kharida kharidi khareeda khareedi kharidna kharid khareed kharidli
        मार्केट बाजार बाज़ार शॉपिंग दुकान खरीदा खरीदी खरीद खरीदना
        """)
    /// Before one of those: "kha li".
    static let helpers = set("le kha pi ले खा पी")
    static let skipped = set("skipped")
    static let chhodi = set("chhodi chodi chhoddi छोड़ी छोड़")

    /// What you did. English, so whoever did it stands right before.
    static let did = set("""
        took had popped swallowed gulped downed ate drank walked ran jogged cycled swam did went woke got came reached slept paid bought finished made cooked cleaned washed brushed showered bathed
        meditated stretched read played watched weighed worked trained lifted booked ordered studied
        """)
    /// Of these, the ones that can follow a medicine with no comma, as something new: "had my tablets
    /// checked" is not two things.
    static let goesOn = set("took had ate drank walked ran jogged cycled swam did went woke got came reached slept meditated showered")
    static let hindiDid = set("piya pee peeli kiya kiye kari karke karne gaya gayi gaye aaya aayi utha uthi soya nahaya bhar bhara पिया पी किया करके गया गई आया उठा")
    /// Still to do. A medicine in the same clause isn't taken, and a time in it is that errand's.
    static let todo = set("need buy get pay remind book order call bring renew water pick wash clean cook")

    // MARK: Time

    static let parts: [String: ClosedRange<Int>] = {
        var out: [String: ClosedRange<Int>] = [:]
        // A little wide: breakfast can be late.
        for w in set("morning subah subeh savere breakfast brunch nashta nashte naashta woke utha uthi सुबह नाश्ता नाश्ते उठा") { out[w] = 4...13 }
        for w in set("noon lunch afternoon dopahar dopeher दोपहर") { out[w] = 11...17 }
        for w in set("evening shaam sham शाम") { out[w] = 15...21 }
        for w in set("night tonight raat dinner supper bedtime bed रात") { out[w] = 18...27 }
        return out
    }()
    static let ofDay = set("morning subah subeh savere noon afternoon dopahar dopeher evening shaam sham night tonight raat सुबह दोपहर शाम रात")
    static let clock = set("am pm baje बजे")
    static let minutes = set("minute minutes min mins मिनट")
    static let hours = set("hour hours hr hrs ghanta ghante घंटे घंटा")
    static let ago = set("ago pehle पहले")
    static let today = set("today aaj todays now abhi आज अभी")
    /// They say which dose, so they have to be reckoned with.
    static let whens = ofDay.union(clock).union(minutes).union(hours).union(ago)

    /// Hours go by with these: what came before them wasn't just now.
    static let longAfter = hours.union(set("""
        slept soya soyi sleep nap napped rest bed woke wake utha uthi work worked office class kaam gym trained home ghar came reached studied exam market shopping movie match
        सोया सोई नींद उठा काम ऑफिस घर जिम
        """))
    static let both = set("both dono दोनों")

    // MARK: Small words

    static let joiners = set("and aur then phir fir but lekin magar और फिर लेकिन मगर")
    static let small = set("the a an both all just only also too plus and aur ki ka ke ko wali wala bhi hi dono sab sabhi saari sari saare sare daily usual regular todays aaj और की का के को वाली वाला भी ही दोनों सब सभी सारी सारे आज")
    static let adverbs = set("just already finally also then so okay ok yes yeah yep now today and aur phir fir well hi hey hello first abhi aaj haan ji to toh late early और फिर अभी आज हाँ हां जी तो")
    static let around = set("at around about in the on with after before right just now today aaj abhi late early time ke ki ko mein me my an a को के की में आज अभी")
    static let tail = set("too also bhi already finally as well thanks please ok okay done hi भी ही")
    static let aux = set("thi tha the hai hain he h थी था थे है हैं")
    static let fillers = set("""
        some few of on in at from with mein me se ke ka ki ko wali wala as well good great nice thanks please done only plus right time daily usual regular really very bit little lot
        hai hain tha thi the h bhi hi dono sab sabhi saari sari saare sare both all में से के का की को वाली वाला है हैं था थी थे भी ही दोनों सब सभी सारी सारे
        """)
    /// Has to be followed by something in the same clause: "need to", "with" and "my" say nothing yet.
    static let leads = set("the a an my some of on in at from with to for need buy get pay remind book order call bring renew pick take have had this is was are were about around half and aur then but plus lekin magar few very really little only just right meri mera mere apni apna मेरी मेरा और")
    static let states = set("tired sleepy good great better fine okay ok hungry full fresh awake home hot cold dizzy thirsty")
    static let numbers: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30, "forty": 40, "fortyfive": 45, "fifty": 50, "sixty": 60,
        "double": 2, "ek": 1, "do": 2, "teen": 3, "char": 4, "chaar": 4, "paanch": 5, "das": 10, "bees": 20, "tees": 30, "एक": 1, "दो": 2, "तीन": 3, "चार": 4, "पांच": 5, "दस": 10, "बीस": 20,
    ]

    // MARK: Food and everyday things

    static let meals = set("breakfast lunch dinner supper brunch nashta nashte naashta khana khane food meal meals snack snacks bed bedtime नाश्ता नाश्ते खाना खाने")
    /// Also taken along, not only taken.
    static let carried = set("laptop phone book ticket tickets clothes bike car cycle package parcel plants plate cup glass bottle")
    /// "With milk", "doodh ke saath"; but "vitamin D milk" is something else.
    static let drinks = set("water milk juice tea coffee curd paani doodh chai dahi पानी दूध चाय दही")
    static let food = drinks.union(set("""
        poha idli idlis dosa dosas upma sambar rasam vada paratha parathas roti rotis chapati chapatis rice chawal dal daal rajma chole chana paneer sabzi sabji raita khichdi biryani pulao pav bhaji maggi naan kadhi paya
        egg eggs omelette omelet omlette toast bread butter cheese oats oatmeal porridge muesli cereal granola yogurt yoghurt smoothie shake lassi chaas buttermilk soup salad sandwich sandwiches wrap burger pizza pasta noodles fries
        chicken fish mutton tofu beans lentils banana bananas apple apples orange oranges grapes papaya watermelon mangoes berries fruit fruits almonds badam walnuts nuts seeds dates raisins peanuts makhana sprouts
        potato potatoes tomato tomatoes onion onions spinach palak vegetables veggies biscuits cookies chips chocolate cake icecream sweets kheer halwa samosa samosas namkeen
        protein whey filter black green lemon nimbu sugar glass glasses cup cups bowl bowls plate plates slice slices piece pieces spoon spoons katori
        पोहा रोटी चावल दाल अंडा अंडे केला सेब दूध पनीर सब्जी पराठा इडली डोसा
        """))
    static let body = set("weight weigh bp blood pressure sugar fasting glucose pulse temperature temp oxygen vajan wajan वजन")
    static let units = minutes.union(hours).union(set("km kms kilometre kilometres kilometer kilometers miles steps m kg kgs kilo kilos lb lbs pounds gram grams ml litre litres liter liters percent bpm degrees reps rep sets set floors pages rounds laps k"))
    static let things = set("""
        gym workout exercise walk run jog swim yoga stretching stretches meditation treadmill cycle cycling cardio legs chest arms abs squat squats deadlift deadlifts bench press row rows curls lunges plank planks pushup pushups pullup pullups situps push pull ups incline speed
        work office home ghar kaam meeting meetings call calls laptop email emails class study homework exam book pages bank news tv movie music game match phone internet wifi
        bath shower teeth face hair nap sleep rest laundry clothes dishes room kitchen house floor bathroom cooking cleaning groceries grocery shopping market
        bill bills rent electricity bijli power gas insurance premium subscription recharge parcel package plants car bike petrol fuel ticket tickets
        bananas soap shampoo toothpaste detergent tissues batteries headache fever bukhar cold cough empty stomach
        जिम योग काम घर बिल बिजली बुखार ऑफिस
        """)
}
