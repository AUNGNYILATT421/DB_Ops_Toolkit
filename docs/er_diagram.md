# ER diagram: HotelBooking

Third normal form: every non-key column depends only on its table's key. Locations are split into
`countries` → `cities` → `hotels` so a city name is stored once, and the price a guest paid is kept on
`bookings.total_amount` because it is a historical fact (room prices change later).

```mermaid
erDiagram
    countries ||--o{ cities : has
    countries ||--o{ customers : "home country"
    cities ||--o{ hotels : has
    hotels ||--o{ rooms : has
    room_types ||--o{ rooms : classifies
    customers ||--o{ bookings : makes
    rooms ||--o{ bookings : "is booked in"
    bookings ||--o{ payments : "paid by"

    countries {
        smallint country_id PK
        char iso_code UK
        nvarchar country_name
    }
    cities {
        int city_id PK
        smallint country_id FK
        nvarchar city_name
    }
    hotels {
        int hotel_id PK
        int city_id FK
        nvarchar hotel_name
        tinyint star_rating "1-5"
        datetime2 created_at
    }
    room_types {
        tinyint room_type_id PK
        nvarchar type_name UK
        tinyint max_guests
    }
    rooms {
        int room_id PK
        int hotel_id FK
        tinyint room_type_id FK
        decimal base_price
    }
    customers {
        int customer_id PK
        varchar email UK
        nvarchar full_name
        smallint country_id FK
        datetime2 created_at
    }
    bookings {
        bigint booking_id PK
        int customer_id FK
        int room_id FK
        date check_in
        date check_out "> check_in"
        varchar booking_status "PENDING|CONFIRMED|CANCELLED"
        decimal total_amount
        datetime2 created_at
    }
    payments {
        bigint payment_id PK
        bigint booking_id FK
        varchar payment_method
        decimal amount
        datetime2 paid_at
        varchar payment_status
    }
```

## Non-relational side (MongoDB)

| Collection | Why a document store | Indexes |
| --- | --- | --- |
| `reviews` | Free text, optional tags and sub-scores that vary per review | `{hotel_id, created_at}`, `{tags}` |
| `search_events` | High-volume, append-only, short-lived | TTL on `ts` (30 days), `{city_id, ts}` |

`reviews.hotel_id` and `customer_id` refer to the SQL Server keys; the link is kept in the application, not enforced by the database.
