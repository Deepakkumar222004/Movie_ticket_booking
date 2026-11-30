-- =====================================================================
-- Problem Statement:
-- Movie ticket booking data contains information about customers,
-- movies, theatres, shows, bookings, seats and payments.
-- This project uses SQL to analyze booking trends, ticket sales,
-- revenue performance, customer behavior and theatre utilization.
-- The goal is to identify business insights and help management
-- make better decisions using data.
--
-- ETL / ELT Process:
-- Extract: Ingest raw customer records and transactional booking data into staging/core tables.
-- Load: Populate normalized Pan-India relational tables (theaters, screens, seats, movies, shows, bookings, payments).
-- Transform: Clean NULLs, standardize text/date formats, and deduplicate records into clean tables & analytical views.
-- Analyze: Compute executive KPIs for revenue, seat occupancy, payment leakage, and customer retention.
-- =====================================================================

/* =====================================================================
   PAN-INDIA THEATRE OPERATIONS & REVENUE ANALYTICS (PVR/INOX-STYLE)
   Dialect : MySQL 8.0.16+   (Recursive CTEs + Window Functions + CHECK)
   Scale   : 20 Theaters | 60 Screens | 3,000 Seats | 50 Movies |
             2,500 Customers | 1,500 Shows | 10,000 Bookings |
             20,000 Booking Seats | 10,000 Payments | 200 Raw CRM Rows
             (Total: 47,330 Records — 100% Self-Contained, No CSV Needed)

   PARTS
     1  DDL: CREATE, ALTER, DROP, constraints, data types  (+ Synthetic Data Load)
     2  Aggregation & HAVING
     3  Joins: customers & bookings, multi-table, unmatched, self join
     4  Functions: string, date, math
     5  Data cleaning: NULLs, CASE WHEN, duplicates, standardizing
     6  Window functions: ROW_NUMBER, RANK, DENSE_RANK, LAG / LEAD
     7  KPIs: customer, occupancy & Pan-India revenue analysis

   Revenue rule used everywhere:
     Only bookings with booking_status = 'Confirmed' count as revenue.
   ===================================================================== */


/* =====================================================================
   PART 1 — DDL: CREATE, ALTER, DROP, CONSTRAINTS, DATA TYPES + LOAD
   ===================================================================== */

DROP DATABASE IF EXISTS movie_ticket_booking;
CREATE DATABASE movie_ticket_booking;
USE movie_ticket_booking;

-- 1.1 CREATE TABLE with data types + constraints ----------------------
CREATE TABLE customers (
    customer_id    INT           PRIMARY KEY,
    customer_name  VARCHAR(100)  NOT NULL,
    email          VARCHAR(100)  UNIQUE,
    phone          VARCHAR(10),                  -- widened later via ALTER
    gender         VARCHAR(10),
    date_of_birth  DATE,
    city           VARCHAR(50)
);

CREATE TABLE movies (
    movie_id          INT           PRIMARY KEY,
    movie_name        VARCHAR(100)  NOT NULL,
    genre             VARCHAR(50)   NOT NULL,
    language          VARCHAR(30)   NOT NULL,
    duration_minutes  INT           NOT NULL CHECK (duration_minutes > 0),
    release_date      DATE          NOT NULL,
    rating            DECIMAL(2,1)  CHECK (rating BETWEEN 0.0 AND 10.0)
);

CREATE TABLE theaters (
    theater_id     INT           PRIMARY KEY,
    theater_name   VARCHAR(100)  NOT NULL,
    location       VARCHAR(100),
    city           VARCHAR(50)   NOT NULL,
    state          VARCHAR(50)   NOT NULL,
    total_screens  INT           NOT NULL CHECK (total_screens > 0)
);

CREATE TABLE screens (
    screen_id    INT          PRIMARY KEY,
    theater_id   INT          NOT NULL,
    screen_name  VARCHAR(50)  NOT NULL,
    screen_type  VARCHAR(30)  DEFAULT 'Standard',
    total_seats  INT          NOT NULL CHECK (total_seats > 0),
    CONSTRAINT fk_screen_theater FOREIGN KEY (theater_id) REFERENCES theaters(theater_id)
);

CREATE TABLE seats (
    seat_id      INT          PRIMARY KEY,
    screen_id    INT          NOT NULL,
    seat_number  VARCHAR(10)  NOT NULL,
    seat_type    VARCHAR(20)  NOT NULL DEFAULT 'Regular',
    seat_status  VARCHAR(20)  NOT NULL DEFAULT 'Available',
    CONSTRAINT fk_seat_screen FOREIGN KEY (screen_id) REFERENCES screens(screen_id)
);

CREATE TABLE shows (
    show_id       INT            PRIMARY KEY,
    movie_id      INT            NOT NULL,
    screen_id     INT            NOT NULL,
    show_date     DATE           NOT NULL,
    show_time     TIME           NOT NULL,
    ticket_price  DECIMAL(10,2)  NOT NULL,
    CONSTRAINT fk_show_movie  FOREIGN KEY (movie_id)  REFERENCES movies(movie_id),
    CONSTRAINT fk_show_screen FOREIGN KEY (screen_id) REFERENCES screens(screen_id)
);

CREATE TABLE bookings (
    booking_id      INT            PRIMARY KEY,
    customer_id     INT            NOT NULL,
    show_id         INT            NOT NULL,
    booking_date    DATETIME       NOT NULL,
    total_amount    DECIMAL(10,2)  NOT NULL CHECK (total_amount >= 0),
    booking_status  ENUM('Confirmed', 'Cancelled', 'Pending') NOT NULL DEFAULT 'Pending',
    CONSTRAINT fk_booking_customer FOREIGN KEY (customer_id) REFERENCES customers(customer_id),
    CONSTRAINT fk_booking_show     FOREIGN KEY (show_id)     REFERENCES shows(show_id)
);

CREATE TABLE booking_seats (
    booking_seat_id  INT  PRIMARY KEY,
    booking_id       INT  NOT NULL,
    seat_id          INT  NOT NULL,
    CONSTRAINT fk_bs_booking FOREIGN KEY (booking_id) REFERENCES bookings(booking_id),
    CONSTRAINT fk_bs_seat    FOREIGN KEY (seat_id)    REFERENCES seats(seat_id)
);

CREATE TABLE payments (
    payment_id      INT            PRIMARY KEY,
    booking_id      INT            NOT NULL,
    payment_date    DATETIME       NOT NULL,
    amount          DECIMAL(10,2)  NOT NULL CHECK (amount >= 0),
    payment_method  VARCHAR(20)    NOT NULL,
    payment_status  ENUM('Success', 'Failed', 'Refunded') NOT NULL,
    CONSTRAINT fk_payment_booking FOREIGN KEY (booking_id) REFERENCES bookings(booking_id)
);

-- 1.2 ALTER TABLE -----------------------------------------------------
ALTER TABLE customers ADD COLUMN segment VARCHAR(20) DEFAULT 'Regular';
ALTER TABLE customers MODIFY COLUMN phone VARCHAR(15);
ALTER TABLE shows ADD CONSTRAINT chk_ticket_price CHECK (ticket_price BETWEEN 50 AND 2500);

ALTER TABLE theaters RENAME COLUMN location TO area_location;
ALTER TABLE theaters RENAME COLUMN area_location TO location;

-- 1.3 DROP vs TRUNCATE vs DELETE --------------------------------------
CREATE TABLE temp_promo (promo_code VARCHAR(15) PRIMARY KEY, discount_pct INT);
INSERT INTO temp_promo VALUES ('PANINDIA20', 20), ('WEEKDAY10', 10);
DELETE FROM temp_promo WHERE promo_code = 'WEEKDAY10';
TRUNCATE TABLE temp_promo;
DROP TABLE IF EXISTS temp_promo;

-- 1.4 Constraints in action (uncomment one at a time to verify failures)
-- INSERT INTO movies VALUES (999, 'Bad Movie', 'Drama', 'Hindi', -10, '2025-01-01', 7.5);
-- INSERT INTO shows VALUES (999, 1, 1, '2025-05-01', '18:00:00', 5000);
-- INSERT INTO bookings VALUES (99999, 9999, 1, NOW(), 500, 'Confirmed');


-- 1.5 PAN-INDIA HIGH-VOLUME SYNTHETIC DATA LOAD (47,330 Total Rows) ---
-- Increase recursion depth so WITH RECURSIVE can generate 10,000 rows smoothly
SET SESSION cte_max_recursion_depth = 15000;

-- (a) 20 Theaters across 10 Major Indian Cities (South, West, North, East)
INSERT INTO theaters (theater_id, theater_name, location, city, state, total_screens) VALUES
 ( 1, 'PVR Sathyam Cinemas',     'Royapettah',        'Chennai',    'Tamil Nadu',  3),
 ( 2, 'PVR Phoenix Marketcity',  'Velachery',         'Chennai',    'Tamil Nadu',  3),
 ( 3, 'PVR Brookefields',        'RS Puram',          'Coimbatore', 'Tamil Nadu',  3),
 ( 4, 'INOX Prozone Mall',       'Saravanampatti',    'Coimbatore', 'Tamil Nadu',  3),
 ( 5, 'INOX Orion Mall',         'Rajajinagar',       'Bengaluru',  'Karnataka',   3),
 ( 6, 'PVR Forum Koramangala',   'Koramangala',       'Bengaluru',  'Karnataka',   3),
 ( 7, 'PVR ICON Phoenix',        'Lower Parel',       'Mumbai',     'Maharashtra', 3),
 ( 8, 'INOX R-City Mall',        'Ghatkopar',         'Mumbai',     'Maharashtra', 3),
 ( 9, 'PVR Select CITYWALK',     'Saket',             'Delhi',      'Delhi NCR',   3),
 (10, 'INOX Nehru Place',        'Nehru Place',       'Delhi',      'Delhi NCR',   3),
 (11, 'AMB Cinemas (PVR)',       'Gachibowli',        'Hyderabad',  'Telangana',   3),
 (12, 'PVR Next Galleria',       'Punjagutta',        'Hyderabad',  'Telangana',   3),
 (13, 'PVR Lulu Mall',           'Edappally',         'Kochi',      'Kerala',      3),
 (14, 'INOX Centre Square',      'MG Road',           'Kochi',      'Kerala',      3),
 (15, 'INOX South City Mall',    'Prince Anwar Shah', 'Kolkata',    'West Bengal', 3),
 (16, 'PVR Mani Square',         'Kankurgachi',       'Kolkata',    'West Bengal', 3),
 (17, 'PVR ICON Pavillion',      'SB Road',           'Pune',       'Maharashtra', 3),
 (18, 'INOX Bund Garden',        'Camp',              'Pune',       'Maharashtra', 3),
 (19, 'PVR Acropolis Mall',      'Thaltej',           'Ahmedabad',  'Gujarat',     3),
 (20, 'INOX Himalaya Mall',      'Drive-In Road',     'Ahmedabad',  'Gujarat',     3);

-- (b) 60 Screens (3 screens per theater: IMAX, Dolby Atmos, Standard | 50 seats each)
INSERT INTO screens (screen_id, theater_id, screen_name, screen_type, total_seats)
WITH RECURSIVE seq(n) AS (
    SELECT 1 UNION ALL SELECT n + 1 FROM seq WHERE n < 60
)
SELECT
    n AS screen_id,
    ((n - 1) DIV 3) + 1 AS theater_id,
    CONCAT('Audi ', ((n - 1) MOD 3) + 1) AS screen_name,
    CASE ((n - 1) MOD 3)
        WHEN 0 THEN 'IMAX'
        WHEN 1 THEN 'Dolby Atmos'
        ELSE 'Standard'
    END AS screen_type,
    50 AS total_seats
FROM seq;

-- (c) 3,000 Seats (50 seats per screen across 60 screens: Rows A–E, Seats 1–10)
INSERT INTO seats (seat_id, screen_id, seat_number, seat_type, seat_status)
WITH RECURSIVE seq(n) AS (
    SELECT 1 UNION ALL SELECT n + 1 FROM seq WHERE n < 3000
)
SELECT
    n AS seat_id,
    ((n - 1) DIV 50) + 1 AS screen_id,
    CONCAT(
        ELT((((n - 1) MOD 50) DIV 10) + 1, 'A', 'B', 'C', 'D', 'E'),
        (((n - 1) MOD 10) + 1)
    ) AS seat_number,
    CASE
        WHEN ((n - 1) MOD 50) < 25 THEN 'Regular'
        WHEN ((n - 1) MOD 50) < 40 THEN 'Premium'
        ELSE 'Recliner'
    END AS seat_type,
    'Available' AS seat_status
FROM seq;

-- (d) 50 Pan-India Movies across 8 Languages (Movie 50 intentionally unscheduled)
INSERT INTO movies (movie_id, movie_name, genre, language, duration_minutes, release_date, rating) VALUES
 ( 1, 'Jawan',                   'Action',     'Hindi',     169, '2025-01-05', 8.1),
 ( 2, 'Stree 2',                 'Comedy',     'Hindi',     149, '2025-01-18', 8.3),
 ( 3, '12th Fail',               'Drama',      'Hindi',     147, '2025-02-02', 9.0),
 ( 4, 'Chhaava',                 'Historical', 'Hindi',     161, '2025-02-14', 8.5),
 ( 5, 'Animal',                  'Action',     'Hindi',     201, '2025-03-01', 7.4),
 ( 6, 'Pathaan',                 'Action',     'Hindi',     146, '2025-03-20', 7.6),
 ( 7, 'Laapataa Ladies',         'Comedy',     'Hindi',     122, '2025-04-08', 8.8),
 ( 8, 'Fighter',                 'Action',     'Hindi',     166, '2025-05-11', 7.5),
 ( 9, 'Shaitaan',                'Thriller',   'Hindi',     132, '2025-06-03', 7.7),
 (10, 'Singham Again',           'Action',     'Hindi',     144, '2025-07-19', 7.1),
 (11, 'Vikram',                  'Action',     'Tamil',     175, '2025-01-12', 8.9),
 (12, 'Amaran',                  'Drama',      'Tamil',     167, '2025-02-20', 8.7),
 (13, 'Meiyazhagan',             'Drama',      'Tamil',     177, '2025-03-15', 8.6),
 (14, 'Maharaja',                'Thriller',   'Tamil',     141, '2025-04-10', 8.8),
 (15, 'Coolie',                  'Action',     'Tamil',     172, '2025-05-01', 8.2),
 (16, 'Jailer',                  'Action',     'Tamil',     168, '2025-05-24', 8.0),
 (17, 'Leo',                     'Action',     'Tamil',     164, '2025-06-14', 7.8),
 (18, 'Lubber Pandhu',           'Drama',      'Tamil',     146, '2025-07-05', 8.5),
 (19, 'Kalki 2898 AD',           'Sci-Fi',     'Telugu',    180, '2025-01-25', 8.0),
 (20, 'Pushpa 2: The Rule',      'Action',     'Telugu',    195, '2025-03-10', 7.9),
 (21, 'RRR',                     'Action',     'Telugu',    187, '2025-04-18', 8.8),
 (22, 'Hanu-Man',                'Fantasy',    'Telugu',    158, '2025-05-12', 8.1),
 (23, 'Devara',                  'Action',     'Telugu',    176, '2025-06-05', 7.5),
 (24, 'Salaar',                  'Action',     'Telugu',    175, '2025-06-28', 7.9),
 (25, 'Hi Nanna',                'Romance',    'Telugu',    155, '2025-07-22', 8.3),
 (26, 'Lucky Baskhar',           'Thriller',   'Telugu',    148, '2025-08-15', 8.4),
 (27, 'Manjummel Boys',          'Thriller',   'Malayalam', 135, '2025-02-08', 8.7),
 (28, 'Aavesham',                'Comedy',     'Malayalam', 158, '2025-03-22', 8.4),
 (29, 'Premalu',                 'Romance',    'Malayalam', 156, '2025-04-28', 8.1),
 (30, 'Aadujeevitham',           'Drama',      'Malayalam', 172, '2025-06-15', 8.5),
 (31, 'Bramayugam',              'Thriller',   'Malayalam', 139, '2025-07-30', 8.2),
 (32, 'Kishkindha Kaandam',      'Thriller',   'Malayalam', 133, '2025-08-25', 8.6),
 (33, 'Kantara',                 'Thriller',   'Kannada',   148, '2025-02-28', 8.9),
 (34, 'KGF Chapter 2',           'Action',     'Kannada',   168, '2025-05-20', 8.4),
 (35, 'Sapta Sagaradaache Ello', 'Romance',    'Kannada',   142, '2025-07-04', 8.3),
 (36, 'Charlie 777',             'Drama',      'Kannada',   164, '2025-08-09', 8.7),
 (37, 'Sairat',                  'Romance',    'Marathi',   174, '2025-04-02', 8.5),
 (38, 'Baipan Bhaari Deva',      'Drama',      'Marathi',   137, '2025-07-19', 8.2),
 (39, 'Ved',                     'Romance',    'Marathi',   148, '2025-09-04', 7.9),
 (40, 'Nach Ga Ghuma',           'Comedy',     'Marathi',   136, '2025-09-21', 7.8),
 (41, 'Bohurupi',                'Thriller',   'Bengali',   145, '2025-05-09', 8.3),
 (42, 'Khadaan',                 'Action',     'Bengali',   152, '2025-08-14', 7.8),
 (43, 'Pradhan',                 'Drama',      'Bengali',   150, '2025-09-12', 7.7),
 (44, 'Interstellar (Re-Rel)',   'Sci-Fi',     'English',   169, '2025-03-29', 9.2),
 (45, 'Dune: Part Two',          'Sci-Fi',     'English',   166, '2025-06-21', 8.8),
 (46, 'Oppenheimer',             'Drama',      'English',   180, '2025-08-29', 8.6),
 (47, 'Deadpool & Wolverine',    'Action',     'English',   128, '2025-09-18', 8.0),
 (48, 'Inside Out 2',            'Comedy',     'English',    96, '2025-10-05', 8.1),
 (49, 'Spider-Man: Across SV',   'Sci-Fi',     'English',   140, '2025-10-20', 8.9),
 (50, 'Indie Festival Cut',      'Drama',      'Hindi',     118, '2025-12-20', 7.1); -- Unscheduled movie

-- (e) 2,500 Customers across 10 Major Indian Cities (Customers 2401..2500 have 0 bookings)
INSERT INTO customers (customer_id, customer_name, email, phone, gender, date_of_birth, city)
WITH RECURSIVE seq(n) AS (
    SELECT 1 UNION ALL SELECT n + 1 FROM seq WHERE n < 2500
)
SELECT
    n AS customer_id,
    CONCAT(
        ELT(((n - 1) MOD 20) + 1,
            'Aarav','Priya','Rohan','Ananya','Vikram','Divya','Karthik','Sneha','Aditya','Meera',
            'Arjun','Kavya','Rahul','Nisha','Siddharth','Pooja','Nikhil','Shreya','Varun','Lakshmi'),
        ' ',
        ELT(((n * 3) MOD 20) + 1,
            'Sharma','Nair','Reddy','Patel','Iyer','Verma','Menon','Gupta','Rao','Das',
            'Kulkarni','Pillai','Mehta','Subramanian','Joshi','Banerjee','Bhat','Chatterjee','Kumar','Singh')
    ) AS customer_name,
    CASE WHEN n MOD 23 = 0 THEN NULL
         ELSE CONCAT('user', n, '@', ELT((n MOD 4) + 1, 'gmail.com', 'yahoo.com', 'outlook.com', 'hotmail.com'))
    END AS email,
    CASE WHEN n MOD 19 = 0 THEN NULL
         ELSE CONCAT('9', LPAD((n * 7919) MOD 1000000000, 9, '0'))
    END AS phone,
    IF(n MOD 2 = 0, 'Female', 'Male') AS gender,
    DATE_ADD('1980-01-01', INTERVAL (n * 23) MOD 9500 DAY) AS date_of_birth,
    CASE WHEN n MOD 29 = 0 THEN NULL
         ELSE ELT((n MOD 10) + 1,
             'Chennai','Coimbatore','Bengaluru','Mumbai','Delhi','Hyderabad','Kochi','Kolkata','Pune','Ahmedabad')
    END AS city
FROM seq;

-- (f) 1,500 Shows across 60 Screens & 49 Movies (Movie 50 intentionally unscheduled)
INSERT INTO shows (show_id, movie_id, screen_id, show_date, show_time, ticket_price)
WITH RECURSIVE seq(n) AS (
    SELECT 1 UNION ALL SELECT n + 1 FROM seq WHERE n < 1500
)
SELECT
    n AS show_id,
    ((n - 1) MOD 49) + 1 AS movie_id,
    ((n - 1) MOD 60) + 1 AS screen_id,
    DATE_ADD('2025-01-10', INTERVAL ((n * 7) MOD 345) DAY) AS show_date,
    ELT((n MOD 4) + 1, '10:30:00', '14:30:00', '18:30:00', '21:30:00') AS show_time,
    CASE ((n - 1) MOD 3)
        WHEN 0 THEN 420.00   -- IMAX
        WHEN 1 THEN 300.00   -- Dolby Atmos
        ELSE 200.00          -- Standard
    END AS ticket_price
FROM seq;

-- (g) 10,000 Bookings across Customers 1..2400 (Customers 2401..2500 have 0 bookings)
INSERT INTO bookings (booking_id, customer_id, show_id, booking_date, total_amount, booking_status)
WITH RECURSIVE seq(n) AS (
    SELECT 1 UNION ALL SELECT n + 1 FROM seq WHERE n < 10000
)
SELECT
    seq.n AS booking_id,
    ((seq.n * 7) MOD 2400) + 1 AS customer_id,
    sh.show_id,
    TIMESTAMP(
        DATE_SUB(sh.show_date, INTERVAL (seq.n MOD 4) DAY),
        SEC_TO_TIME((seq.n * 317) MOD 86400)
    ) AS booking_date,
    ((seq.n MOD 3) + 1) * sh.ticket_price AS total_amount,
    CASE
        WHEN seq.n MOD 10 IN (0, 1, 2, 3, 4, 5, 6, 7) THEN 'Confirmed'  -- 80% Confirmed
        WHEN seq.n MOD 10 = 8 THEN 'Cancelled'                          -- 10% Cancelled
        ELSE 'Pending'                                                  -- 10% Pending
    END AS booking_status
FROM seq
JOIN shows sh ON sh.show_id = ((seq.n - 1) MOD 1500) + 1;

-- (h) 20,000 Booking_Seats (1 to 3 seats mapped to the exact screen of each booking's show)
INSERT INTO booking_seats (booking_seat_id, booking_id, seat_id)
SELECT
    (b.booking_id * 10) + k.seat_offset AS booking_seat_id,
    b.booking_id,
    ((sh.screen_id - 1) * 50) + (((b.booking_id + k.seat_offset) MOD 50) + 1) AS seat_id
FROM bookings b
JOIN shows sh ON sh.show_id = b.show_id
JOIN (
    SELECT 1 AS seat_offset
    UNION ALL SELECT 2
    UNION ALL SELECT 3
) k ON k.seat_offset <= ((b.booking_id MOD 3) + 1);

-- (i) 10,000 Payments matching all 10,000 Bookings
INSERT INTO payments (payment_id, booking_id, payment_date, amount, payment_method, payment_status)
SELECT
    b.booking_id AS payment_id,
    b.booking_id,
    DATE_ADD(b.booking_date, INTERVAL 2 MINUTE) AS payment_date,
    b.total_amount AS amount,
    ELT((b.booking_id MOD 4) + 1, 'UPI', 'Card', 'NetBanking', 'Wallet') AS payment_method,
    CASE b.booking_status
        WHEN 'Confirmed' THEN 'Success'
        WHEN 'Cancelled' THEN 'Refunded'
        ELSE 'Failed'
    END AS payment_status
FROM bookings b;

-- (j) 200 Raw CRM Records for Part 5 Data Cleaning (messy whitespace, duplicates, mixed formats)
CREATE TABLE customers_raw (
    raw_id         INT,
    cust_name      VARCHAR(100),
    email          VARCHAR(100),
    phone          VARCHAR(30),
    city           VARCHAR(50),
    date_of_birth  VARCHAR(20),
    gender         VARCHAR(10)
);

INSERT INTO customers_raw
WITH RECURSIVE seq(n) AS (
    SELECT 1 UNION ALL SELECT n + 1 FROM seq WHERE n < 200
)
SELECT
    n AS raw_id,
    CASE (n MOD 4)
        WHEN 0 THEN CONCAT('  ', LOWER(ELT((n MOD 10) + 1, 'aarav sharma','priya nair','rohan reddy','ananya patel','vikram iyer','divya verma','karthik menon','sneha gupta','aditya rao','meera das')), '  ')
        WHEN 1 THEN UPPER(ELT((n MOD 10) + 1, 'aarav sharma','priya nair','rohan reddy','ananya patel','vikram iyer','divya verma','karthik menon','sneha gupta','aditya rao','meera das'))
        WHEN 2 THEN ELT((n MOD 10) + 1, 'Aarav  Sharma','Priya  Nair','Rohan  Reddy','Ananya  Patel','Vikram  Iyer','Divya  Verma','Karthik  Menon','Sneha  Gupta','Aditya  Rao','Meera  Das')
        ELSE ELT((n MOD 10) + 1, 'Aarav Sharma','Priya Nair','Rohan Reddy','Ananya Patel','Vikram Iyer','Divya Verma','Karthik Menon','Sneha Gupta','Aditya Rao','Meera Das')
    END AS cust_name,
    CASE WHEN n MOD 9 = 0 THEN NULL
         WHEN n MOD 2 = 0 THEN UPPER(CONCAT('  ', ELT((n MOD 10) + 1, 'aarav','priya','rohan','ananya','vikram','divya','karthik','sneha','aditya','meera'), '.crm@gmail.com '))
         ELSE CONCAT(ELT((n MOD 10) + 1, 'aarav','priya','rohan','ananya','vikram','divya','karthik','sneha','aditya','meera'), '.crm@gmail.com')
    END AS email,
    CASE WHEN n MOD 7 = 0 THEN ''
         WHEN n MOD 2 = 0 THEN CONCAT('+91 98430-', LPAD((n * 111) MOD 100000, 5, '0'))
         ELSE CONCAT('(984) 30', LPAD((n * 111) MOD 100000, 5, '0'))
    END AS phone,
    ELT((n MOD 10) + 1, 'chennai',' MUMBAI ','Bengaluru','DELHI ',' hyderabad','Coimbatore','KOCHI ','kolkata',' PUNE','ahmedabad ') AS city,
    CASE (n MOD 4)
        WHEN 0 THEN '14/05/1998'
        WHEN 1 THEN '1995-09-22'
        WHEN 2 THEN '10-03-1992'
        ELSE '2000/11/05'
    END AS date_of_birth,
    ELT((n MOD 5) + 1, 'M', 'f', 'Male', 'Female', NULL) AS gender
FROM seq;

-- Performance Indexes for fast 47K+ row analytics
CREATE INDEX idx_bookings_status_date ON bookings(booking_status, booking_date);
CREATE INDEX idx_bookings_customer    ON bookings(customer_id);
CREATE INDEX idx_shows_movie_screen   ON shows(movie_id, screen_id);
CREATE INDEX idx_payments_status      ON payments(payment_method, payment_status);

-- Verify Record Counts Across All 10 Tables (Total = 47,330 rows)
SELECT 'theaters' AS tbl, COUNT(*) AS row_count FROM theaters
UNION ALL SELECT 'screens',       COUNT(*) FROM screens
UNION ALL SELECT 'seats',         COUNT(*) FROM seats
UNION ALL SELECT 'movies',        COUNT(*) FROM movies
UNION ALL SELECT 'customers',     COUNT(*) FROM customers
UNION ALL SELECT 'shows',         COUNT(*) FROM shows
UNION ALL SELECT 'bookings',      COUNT(*) FROM bookings
UNION ALL SELECT 'booking_seats', COUNT(*) FROM booking_seats
UNION ALL SELECT 'payments',      COUNT(*) FROM payments
UNION ALL SELECT 'customers_raw', COUNT(*) FROM customers_raw;


/* =====================================================================
   PART 2 — AGGREGATION & HAVING
   WHERE filters ROWS before grouping; HAVING filters GROUPS after.
   ===================================================================== */

-- 2.1 Bookings count by status
SELECT booking_status, COUNT(*) AS booking_count
FROM bookings
GROUP BY booking_status
ORDER BY booking_count DESC;

-- 2.2 Frequent customers with MORE THAN 4 bookings (HAVING on COUNT)
SELECT customer_id, COUNT(*) AS booking_count
FROM bookings
GROUP BY customer_id
HAVING COUNT(*) > 4
ORDER BY booking_count DESC
LIMIT 20;

-- 2.3 WHERE + HAVING together:
-- "Among confirmed bookings only, which languages earned more than Rs 4,00,000?"
SELECT m.language,
       COUNT(b.booking_id) AS confirmed_bookings,
       SUM(b.total_amount) AS total_revenue
FROM bookings b
JOIN shows  sh ON sh.show_id  = b.show_id
JOIN movies m  ON m.movie_id  = sh.movie_id
WHERE b.booking_status = 'Confirmed'
GROUP BY m.language
HAVING SUM(b.total_amount) > 400000
ORDER BY total_revenue DESC;

-- 2.4 Payment methods with more than 1,500 successful transactions
SELECT payment_method, COUNT(*) AS txn_count, SUM(amount) AS total_collected
FROM payments
WHERE payment_status = 'Success'
GROUP BY payment_method
HAVING COUNT(*) > 1500
ORDER BY total_collected DESC;


/* =====================================================================
   PART 3 — JOINS: CUSTOMERS & BOOKINGS, MULTI-TABLE, UNMATCHED, SELF JOIN
   ===================================================================== */

-- 3.1 INNER JOIN — Show latest bookings with customer name and city
SELECT b.booking_id, b.booking_date, c.customer_name, c.city, b.total_amount, b.booking_status
FROM bookings b
INNER JOIN customers c ON c.customer_id = b.customer_id
ORDER BY b.booking_date DESC
LIMIT 20;

-- 3.2 LEFT JOIN — Customer booking summary (including 0 bookings)
SELECT c.customer_id, c.customer_name, COALESCE(c.city, 'Unknown') AS city,
       COUNT(b.booking_id) AS booking_count
FROM customers c
LEFT JOIN bookings b ON b.customer_id = c.customer_id
GROUP BY c.customer_id, c.customer_name, c.city
ORDER BY booking_count DESC
LIMIT 20;

-- 3.3 FINDING UNMATCHED DATA ------------------------------------------
-- (a) Registered customers who NEVER booked a ticket (100 inactive users: 2401..2500)
SELECT c.customer_id, c.customer_name, c.city
FROM customers c
LEFT JOIN bookings b ON b.customer_id = c.customer_id
WHERE b.booking_id IS NULL
LIMIT 20;

-- (b) Movies with NO shows scheduled yet (Movie 50: Indie Festival Cut)
SELECT m.movie_id, m.movie_name, m.language, m.release_date
FROM movies m
WHERE NOT EXISTS (SELECT 1 FROM shows sh WHERE sh.movie_id = m.movie_id);

-- (c) Seats that were never booked across any show
SELECT se.seat_id, t.city, t.theater_name, sc.screen_name, se.seat_number, se.seat_type
FROM seats se
JOIN screens sc ON sc.screen_id = se.screen_id
JOIN theaters t ON t.theater_id = sc.theater_id
LEFT JOIN booking_seats bs ON bs.seat_id = se.seat_id
WHERE bs.booking_seat_id IS NULL
LIMIT 20;

-- 3.4 MULTI-TABLE JOIN (6 Tables) — Pan-India ticket booking itinerary
SELECT b.booking_id,
       DATE(b.booking_date) AS booked_on,
       c.customer_name,
       t.city,
       t.theater_name,
       sc.screen_name,
       m.movie_name,
       m.language,
       sh.show_date,
       sh.show_time,
       b.total_amount,
       b.booking_status
FROM bookings b
JOIN customers c  ON c.customer_id = b.customer_id
JOIN shows     sh ON sh.show_id    = b.show_id
JOIN movies    m  ON m.movie_id    = sh.movie_id
JOIN screens   sc ON sc.screen_id  = sh.screen_id
JOIN theaters  t  ON t.theater_id  = sc.theater_id
WHERE b.booking_status = 'Confirmed'
ORDER BY b.booking_id
LIMIT 25;

-- 3.5 SELF JOIN — Pairs of theaters operating in the same Indian metro city
SELECT t1.city,
       t1.state,
       t1.theater_name AS theater_1,
       t2.theater_name AS theater_2
FROM theaters t1
JOIN theaters t2
  ON t1.city = t2.city
 AND t1.theater_id < t2.theater_id
ORDER BY t1.city;

-- 3.6 SELF JOIN — Pairs of customers in the same city (referral campaign)
SELECT a.city,
       a.customer_name AS customer_1,
       b.customer_name AS customer_2
FROM customers a
JOIN customers b
  ON a.city = b.city
 AND a.customer_id < b.customer_id
WHERE a.city IS NOT NULL
ORDER BY a.city
LIMIT 20;


/* =====================================================================
   PART 4 — FUNCTIONS: STRING, DATE, MATH
   ===================================================================== */

-- 4.1 STRING functions
SELECT customer_id,
       UPPER(customer_name)                         AS upper_name,
       LOWER(customer_name)                         AS lower_name,
       LENGTH(customer_name)                        AS name_length,
       SUBSTRING_INDEX(customer_name, ' ', 1)       AS first_name,
       SUBSTRING_INDEX(email, '@', -1)              AS email_domain,
       CONCAT(LEFT(phone, 2), '******', RIGHT(phone, 2)) AS masked_phone
FROM customers
LIMIT 15;

-- Email domain distribution across 2,500 Pan-India users
SELECT SUBSTRING_INDEX(email, '@', -1) AS domain, COUNT(*) AS customer_count
FROM customers
WHERE email IS NOT NULL
GROUP BY domain
ORDER BY customer_count DESC;

-- 4.2 DATE & TIME functions
SELECT show_id,
       show_date,
       DATE_FORMAT(show_date, '%d-%b-%Y') AS indian_date,
       DATE_FORMAT(show_date, '%Y-%m')    AS year_month_key,
       DATE_FORMAT(show_time, '%h:%i %p') AS formatted_time,
       MONTHNAME(show_date)               AS month_name,
       QUARTER(show_date)                 AS qtr,
       DAYNAME(show_date)                 AS weekday,
       CASE
           WHEN HOUR(show_time) < 12 THEN 'Morning'
           WHEN HOUR(show_time) < 16 THEN 'Matinee'
           WHEN HOUR(show_time) < 20 THEN 'Evening'
           ELSE 'Night'
       END AS show_slot
FROM shows
LIMIT 15;

-- Customer age calculation using TIMESTAMPDIFF
SELECT customer_id, customer_name, city, date_of_birth,
       TIMESTAMPDIFF(YEAR, date_of_birth, '2025-12-31') AS age_in_2025
FROM customers
LIMIT 15;

-- Advance booking lead time (days booked prior to show_date)
SELECT b.booking_id, DATE(b.booking_date) AS booked_on, sh.show_date,
       DATEDIFF(sh.show_date, DATE(b.booking_date)) AS days_in_advance
FROM bookings b
JOIN shows sh ON sh.show_id = b.show_id
LIMIT 15;

-- 4.3 MATH functions (Ticket pricing & 18% GST breakdown)
SELECT show_id, ticket_price,
       ROUND(ticket_price / 1.18, 2)                    AS base_price,
       ROUND(ticket_price - (ticket_price / 1.18), 2)   AS gst_18_pct,
       CEIL(ticket_price / 50) * 50                     AS rounded_up_50,
       FLOOR(ticket_price * 0.90)                       AS after_10pct_promo
FROM shows
LIMIT 10;

-- Even / Odd booking IDs with MOD (A/B promo experiment split)
SELECT booking_id, IF(MOD(booking_id, 2) = 0, 'Group A', 'Group B') AS ab_test_group
FROM bookings
LIMIT 10;


/* =====================================================================
   PART 5 — DATA CLEANING: NULLs, CASE WHEN, DUPLICATES, STANDARDIZING
   ===================================================================== */

-- 5.1 HANDLING NULLs --------------------------------------------------
SELECT
    COUNT(*) AS total_customers,
    SUM(email IS NULL) AS missing_emails,
    SUM(phone IS NULL) AS missing_phones,
    SUM(city IS NULL)  AS missing_cities
FROM customers;

SELECT customer_id,
       customer_name,
       COALESCE(email, 'not provided')      AS email,
       COALESCE(phone, 'not provided')      AS phone,
       COALESCE(city,  'Unknown')           AS city,
       COALESCE(email, phone, 'no contact') AS best_contact
FROM customers
LIMIT 20;

-- 5.2 CASE WHEN -------------------------------------------------------
-- Categorize bookings by ticket spend
SELECT booking_id, total_amount,
       CASE
           WHEN total_amount >= 1000 THEN 'High'
           WHEN total_amount >=  500 THEN 'Medium'
           ELSE 'Low'
       END AS booking_tier
FROM bookings
LIMIT 15;

-- Conditional aggregation: pivot booking status counts by quarter
SELECT QUARTER(booking_date)                                      AS qtr,
       COUNT(*)                                                   AS total_bookings,
       SUM(CASE WHEN booking_status = 'Confirmed' THEN 1 ELSE 0 END) AS confirmed,
       SUM(CASE WHEN booking_status = 'Cancelled' THEN 1 ELSE 0 END) AS cancelled,
       SUM(CASE WHEN booking_status = 'Pending'   THEN 1 ELSE 0 END) AS pending
FROM bookings
GROUP BY QUARTER(booking_date)
ORDER BY qtr;

-- 5.3 FINDING & REMOVING DUPLICATES -----------------------------------
SELECT LOWER(TRIM(email)) AS clean_email, COUNT(*) AS copies
FROM customers_raw
WHERE email IS NOT NULL
GROUP BY clean_email
HAVING COUNT(*) > 1;

-- 5.4 STANDARDIZING FORMATS + DEDUPLICATION -> customers_clean --------
DROP TABLE IF EXISTS customers_clean;

CREATE TABLE customers_clean AS
WITH step1 AS (
    SELECT raw_id,
           REGEXP_REPLACE(TRIM(cust_name), ' +', ' ')                    AS name_1space,
           NULLIF(LOWER(TRIM(email)), '')                                AS email_clean,
           NULLIF(RIGHT(REGEXP_REPLACE(phone, '[^0-9]', ''), 10), '')    AS phone_clean,
           CONCAT(UPPER(LEFT(TRIM(city), 1)), LOWER(SUBSTRING(TRIM(city), 2))) AS city_clean,
           CASE
             WHEN date_of_birth REGEXP '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN STR_TO_DATE(date_of_birth, '%Y-%m-%d')
             WHEN date_of_birth REGEXP '^[0-9]{4}/[0-9]{2}/[0-9]{2}$' THEN STR_TO_DATE(date_of_birth, '%Y/%m/%d')
             WHEN date_of_birth REGEXP '^[0-9]{2}/[0-9]{2}/[0-9]{4}$' THEN STR_TO_DATE(date_of_birth, '%d/%m/%Y')
             WHEN date_of_birth REGEXP '^[0-9]{2}-[0-9]{2}-[0-9]{4}$' THEN STR_TO_DATE(date_of_birth, '%d-%m-%Y')
           END                                                           AS dob_clean,
           CASE UPPER(LEFT(TRIM(gender), 1))
             WHEN 'M' THEN 'Male'
             WHEN 'F' THEN 'Female'
             ELSE 'Unknown'
           END                                                           AS gender_clean
    FROM customers_raw
),
step2 AS (
    SELECT *,
           CONCAT(UPPER(LEFT(SUBSTRING_INDEX(name_1space, ' ', 1), 1)),
                  LOWER(SUBSTRING(SUBSTRING_INDEX(name_1space, ' ', 1), 2)),
                  ' ',
                  UPPER(LEFT(SUBSTRING_INDEX(name_1space, ' ', -1), 1)),
                  LOWER(SUBSTRING(SUBSTRING_INDEX(name_1space, ' ', -1), 2))) AS customer_name,
           ROW_NUMBER() OVER (
               PARTITION BY COALESCE(email_clean, phone_clean, name_1space)
               ORDER BY raw_id
           ) AS rn
    FROM step1
)
SELECT raw_id, customer_name, email_clean AS email, phone_clean AS phone,
       city_clean AS city, dob_clean AS date_of_birth, gender_clean AS gender
FROM step2
WHERE rn = 1;

SELECT COUNT(*) AS raw_rows FROM customers_raw;
SELECT COUNT(*) AS deduplicated_clean_rows FROM customers_clean;
SELECT * FROM customers_clean ORDER BY raw_id LIMIT 20;


/* =====================================================================
   PART 6 — WINDOW FUNCTIONS: ROW_NUMBER, RANK, DENSE_RANK, LAG / LEAD
   ===================================================================== */

-- 6.1 ROW_NUMBER(): Unique sequential rank of movies by rating
SELECT movie_id, movie_name, language, rating,
       ROW_NUMBER() OVER (ORDER BY rating DESC, movie_id) AS row_num
FROM movies
LIMIT 20;

-- 6.2 RANK() vs DENSE_RANK(): Movie ranking within each Indian language
SELECT movie_name, language, rating,
       RANK()       OVER (PARTITION BY language ORDER BY rating DESC) AS rnk,
       DENSE_RANK() OVER (PARTITION BY language ORDER BY rating DESC) AS dense_rnk
FROM movies;

-- 6.3 Top 2 highest-rated movies in each language (CTE + DENSE_RANK)
WITH ranked_movies AS (
    SELECT movie_id, movie_name, language, rating,
           DENSE_RANK() OVER (PARTITION BY language ORDER BY rating DESC) AS lang_rank
    FROM movies
)
SELECT movie_id, movie_name, language, rating, lang_rank
FROM ranked_movies
WHERE lang_rank <= 2
ORDER BY language, lang_rank;

-- 6.4 LAG() & LEAD(): Compare each customer's booking spend vs previous & next booking
SELECT customer_id, booking_id, DATE(booking_date) AS book_date, total_amount,
       LAG(total_amount)  OVER (PARTITION BY customer_id ORDER BY booking_date, booking_id) AS prev_spend,
       total_amount - LAG(total_amount) OVER (PARTITION BY customer_id ORDER BY booking_date, booking_id) AS spend_diff,
       LEAD(total_amount) OVER (PARTITION BY customer_id ORDER BY booking_date, booking_id) AS next_spend
FROM bookings
WHERE booking_status = 'Confirmed'
LIMIT 25;

-- 6.5 Monthly Revenue Trend & Month-over-Month (MoM) Growth % using LAG()
WITH monthly_rev AS (
    SELECT DATE_FORMAT(booking_date, '%Y-%m') AS rev_month,
           SUM(total_amount)                  AS total_revenue
    FROM bookings
    WHERE booking_status = 'Confirmed'
    GROUP BY DATE_FORMAT(booking_date, '%Y-%m')
),
mom AS (
    SELECT rev_month,
           total_revenue,
           LAG(total_revenue) OVER (ORDER BY rev_month) AS prev_month_revenue
    FROM monthly_rev
)
SELECT rev_month,
       total_revenue,
       prev_month_revenue,
       total_revenue - prev_month_revenue AS revenue_diff,
       ROUND((total_revenue - prev_month_revenue) / NULLIF(prev_month_revenue, 0) * 100, 2) AS mom_growth_pct
FROM mom
ORDER BY rev_month;

-- 6.6 Running Total: Cumulative Pan-India confirmed revenue over time
SELECT DATE(booking_date) AS book_date, booking_id, total_amount,
       SUM(total_amount) OVER (
           ORDER BY booking_date, booking_id
           ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
       ) AS running_revenue
FROM bookings
WHERE booking_status = 'Confirmed'
LIMIT 25;


/* =====================================================================
   PART 7 — KPIs: CUSTOMER, OCCUPANCY & PAN-INDIA REVENUE ANALYSIS
   Fixed reference date '2025-12-31' keeps results reproducible.
   ===================================================================== */

CREATE OR REPLACE VIEW v_booking_details AS
SELECT b.booking_id,
       b.customer_id,
       b.show_id,
       b.booking_date,
       b.total_amount,
       b.booking_status,
       sh.movie_id,
       sh.screen_id,
       sh.show_date,
       sh.show_time,
       sc.theater_id,
       sc.screen_type,
       sc.total_seats AS screen_capacity,
       t.theater_name,
       t.city AS theater_city,
       t.state AS theater_state,
       m.movie_name,
       m.genre,
       m.language
FROM bookings b
JOIN shows    sh ON sh.show_id    = b.show_id
JOIN screens  sc ON sc.screen_id  = sh.screen_id
JOIN theaters t  ON t.theater_id  = sc.theater_id
JOIN movies   m  ON m.movie_id    = sh.movie_id;

-- 7.1 Pan-India Executive KPI Dashboard (One Row Summary)
SELECT
    COUNT(*)                                                                  AS total_bookings,
    SUM(booking_status = 'Confirmed')                                         AS confirmed_bookings,
    ROUND(SUM(CASE WHEN booking_status = 'Confirmed' THEN total_amount END), 2) AS total_revenue,
    ROUND(AVG(CASE WHEN booking_status = 'Confirmed' THEN total_amount END), 2) AS avg_booking_value,
    COUNT(DISTINCT CASE WHEN booking_status = 'Confirmed' THEN customer_id END) AS active_customers,
    ROUND(SUM(booking_status = 'Cancelled') / COUNT(*) * 100, 1)              AS cancel_rate_pct
FROM v_booking_details;

-- 7.2 Box-Office Revenue by Language with % Share of Total
SELECT language,
       COUNT(booking_id) AS confirmed_bookings,
       ROUND(SUM(total_amount), 2) AS revenue,
       ROUND(SUM(total_amount) * 100 / SUM(SUM(total_amount)) OVER (), 1) AS pct_share
FROM v_booking_details
WHERE booking_status = 'Confirmed'
GROUP BY language
ORDER BY revenue DESC;

-- 7.3 Theater-Wise Revenue & Seat Occupancy Rate (%) across 20 Indian Theaters
WITH theater_shows AS (
    SELECT t.theater_id, t.theater_name, t.city, t.state,
           COUNT(DISTINCT sh.show_id) AS total_shows,
           SUM(sc.total_seats)        AS total_capacity
    FROM theaters t
    JOIN screens sc ON sc.theater_id = t.theater_id
    JOIN shows   sh ON sh.screen_id  = sc.screen_id
    GROUP BY t.theater_id, t.theater_name, t.city, t.state
),
theater_sales AS (
    SELECT v.theater_id,
           COUNT(bs.booking_seat_id) AS seats_sold
    FROM v_booking_details v
    JOIN booking_seats bs ON bs.booking_id = v.booking_id
    WHERE v.booking_status = 'Confirmed'
    GROUP BY v.theater_id
),
theater_rev AS (
    SELECT theater_id, SUM(total_amount) AS revenue
    FROM v_booking_details
    WHERE booking_status = 'Confirmed'
    GROUP BY theater_id
)
SELECT ts.theater_name,
       ts.city,
       ts.state,
       ts.total_shows,
       COALESCE(tsa.seats_sold, 0) AS seats_sold,
       ts.total_capacity,
       ROUND(COALESCE(tsa.seats_sold, 0) * 100.0 / NULLIF(ts.total_capacity, 0), 1) AS occupancy_pct,
       ROUND(COALESCE(tr.revenue, 0), 2) AS total_revenue
FROM theater_shows ts
LEFT JOIN theater_sales tsa ON tsa.theater_id = ts.theater_id
LEFT JOIN theater_rev   tr  ON tr.theater_id  = ts.theater_id
ORDER BY total_revenue DESC;

-- 7.4 Revenue Share by Show Time Slot (Morning vs Matinee vs Evening vs Night)
SELECT CASE
           WHEN HOUR(show_time) < 12 THEN 'Morning'
           WHEN HOUR(show_time) < 16 THEN 'Matinee'
           WHEN HOUR(show_time) < 20 THEN 'Evening'
           ELSE 'Night'
       END AS show_slot,
       COUNT(booking_id) AS confirmed_bookings,
       ROUND(SUM(total_amount), 2) AS revenue,
       ROUND(SUM(total_amount) * 100 / SUM(SUM(total_amount)) OVER (), 1) AS revenue_share_pct
FROM v_booking_details
WHERE booking_status = 'Confirmed'
GROUP BY show_slot
ORDER BY revenue DESC;

-- 7.5 Customer Lifetime Value (CLV) — Top 10 Customers Nationwide
SELECT c.customer_id, c.customer_name, COALESCE(c.city, 'Unknown') AS city,
       COUNT(v.booking_id)           AS bookings,
       ROUND(SUM(v.total_amount), 2) AS lifetime_value,
       ROUND(AVG(v.total_amount), 2) AS avg_booking_value,
       DENSE_RANK() OVER (ORDER BY SUM(v.total_amount) DESC) AS clv_rank
FROM customers c
JOIN v_booking_details v ON v.customer_id = c.customer_id
WHERE v.booking_status = 'Confirmed'
GROUP BY c.customer_id, c.customer_name, c.city
ORDER BY lifetime_value DESC
LIMIT 10;

-- 7.6 Repeat-Customer Rate (%)
WITH per_cust AS (
    SELECT customer_id, COUNT(*) AS booking_count
    FROM bookings
    WHERE booking_status = 'Confirmed'
    GROUP BY customer_id
)
SELECT COUNT(*)                                            AS buying_customers,
       SUM(booking_count > 1)                              AS repeat_customers,
       ROUND(SUM(booking_count > 1) / COUNT(*) * 100, 1)   AS repeat_rate_pct
FROM per_cust;

-- 7.7 RFM-Style Customer Segmentation (Recency, Frequency, Monetary)
WITH rfm AS (
    SELECT c.customer_id, c.customer_name,
           DATEDIFF('2025-12-31', MAX(v.booking_date)) AS recency_days,
           COUNT(v.booking_id)                         AS frequency,
           COALESCE(SUM(v.total_amount), 0)            AS monetary
    FROM customers c
    LEFT JOIN v_booking_details v
           ON v.customer_id = c.customer_id
          AND v.booking_status = 'Confirmed'
    GROUP BY c.customer_id, c.customer_name
)
SELECT CASE
           WHEN frequency = 0                          THEN 'Never Booked'
           WHEN frequency >= 4 AND monetary >= 2500    THEN 'Champion'
           WHEN frequency >= 2 AND recency_days <= 150 THEN 'Loyal'
           WHEN recency_days > 180                     THEN 'At Risk'
           ELSE 'Potential'
       END AS customer_segment,
       COUNT(*) AS customer_count,
       ROUND(SUM(monetary), 2) AS segment_revenue
FROM rfm
GROUP BY customer_segment
ORDER BY segment_revenue DESC;

-- 7.8 Write Segment Back to customers Table (UPDATE with JOIN)
SET SQL_SAFE_UPDATES = 0;

UPDATE customers c
JOIN (
    SELECT customer_id, SUM(total_amount) AS monetary, COUNT(*) AS frequency
    FROM bookings
    WHERE booking_status = 'Confirmed'
    GROUP BY customer_id
) s ON s.customer_id = c.customer_id
SET c.segment = CASE
                  WHEN s.frequency >= 4 AND s.monetary >= 2500 THEN 'Champion'
                  WHEN s.monetary >= 1500                      THEN 'Premium'
                  ELSE 'Regular'
                END;

SET SQL_SAFE_UPDATES = 1;

SELECT segment, COUNT(*) AS customer_count FROM customers GROUP BY segment;

-- 7.9 City-Wise Box-Office Performance (All-India 10-City Breakdown)
SELECT theater_city,
       theater_state,
       COUNT(DISTINCT theater_id) AS theaters_count,
       COUNT(booking_id) AS confirmed_bookings,
       ROUND(SUM(total_amount), 2) AS total_revenue
FROM v_booking_details
WHERE booking_status = 'Confirmed'
GROUP BY theater_city, theater_state
ORDER BY total_revenue DESC;

-- 7.10 Payment Method Mix & Failed/Refunded Revenue Leakage
SELECT payment_method,
       COUNT(*) AS total_attempts,
       SUM(payment_status = 'Success') AS successful_txns,
       ROUND(SUM(payment_status = 'Success') * 100.0 / COUNT(*), 1) AS success_rate_pct,
       ROUND(SUM(CASE WHEN payment_status != 'Success' THEN amount ELSE 0 END), 2) AS revenue_leakage
FROM payments
GROUP BY payment_method
ORDER BY total_attempts DESC;

-- =====================================================================
-- END OF SCRIPT
-- =====================================================================