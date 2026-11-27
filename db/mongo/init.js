// Non-relational data: free-form reviews and high-volume search events.
// These fit a document store better than SQL tables: nested fields, flexible shape, append-heavy.
db = db.getSiblingDB("hotel_booking");

db.createCollection("reviews", {
  validator: {
    $jsonSchema: {
      bsonType: "object",
      required: ["hotel_id", "customer_id", "rating", "created_at"],
      properties: {
        hotel_id: { bsonType: "int", description: "matches hotels.hotel_id in SQL Server" },
        customer_id: { bsonType: "int" },
        rating: { bsonType: "int", minimum: 1, maximum: 10 },
        title: { bsonType: "string" },
        body: { bsonType: "string" },
        tags: { bsonType: "array", items: { bsonType: "string" } },
        sub_scores: { bsonType: "object" },
        created_at: { bsonType: "date" },
      },
    },
  },
});
db.reviews.createIndex({ hotel_id: 1, created_at: -1 });
db.reviews.createIndex({ tags: 1 });

// Search events expire after 30 days via a TTL index.
db.createCollection("search_events");
db.search_events.createIndex({ ts: 1 }, { expireAfterSeconds: 60 * 60 * 24 * 30 });
db.search_events.createIndex({ city_id: 1, ts: -1 });

const tagPool = ["clean", "friendly staff", "great location", "noisy", "good breakfast", "pool", "value"];
const reviews = [];
for (let i = 1; i <= 5000; i++) {
  reviews.push({
    hotel_id: NumberInt((i % 1000) + 1),
    customer_id: NumberInt((i * 7) % 20000 + 1),
    rating: NumberInt((i % 10) + 1),
    title: `Review ${i}`,
    body: "Synthetic review text for development.",
    tags: [tagPool[i % tagPool.length], tagPool[(i * 3) % tagPool.length]],
    sub_scores: { cleanliness: (i % 5) + 6, location: (i % 4) + 7, service: (i % 3) + 8 },
    created_at: new Date(Date.UTC(2025, i % 12, (i % 28) + 1)),
  });
}
db.reviews.insertMany(reviews);
print(`[dbops] seeded ${db.reviews.countDocuments()} reviews`);
