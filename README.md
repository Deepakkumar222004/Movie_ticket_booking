# 🎬 Pan-India Movie Ticket Booking & Revenue Analytics

## 📌 Project Overview

This project is a SQL-based Movie Ticket Booking and Revenue Analytics system designed to simulate theatre operations similar to large cinema chains like PVR and INOX.

It analyzes movie bookings, ticket sales, revenue, customer behavior, theatre performance, seat occupancy, and payment transactions using MySQL.

The project uses a synthetic dataset generated entirely through SQL, so no external CSV files are required.

## 🎯 Why I Created This Project

The main goal of this project is to strengthen SQL skills and understand how databases can be used to solve real-world business problems.

It helps analyze business performance, identify revenue trends, understand customer behavior, and generate meaningful insights that can support decision-making.

## 🛠️ Technologies Used

- **Database:** MySQL 8.0+
- **Tool:** MySQL Workbench
- **Language:** SQL
- **Concepts:** Joins, Aggregations, Subqueries, CTEs, Window Functions, Views, Constraints, Indexes, and Data Cleaning

## 📊 Dataset Overview

The project uses synthetic data representing a Pan-India movie theatre business.

| Entity | Records |
|---|---:|
| Theatres | 20 |
| Screens | 60 |
| Seats | 3,000 |
| Movies | 50 |
| Customers | 2,500 |
| Shows | 1,500 |
| Bookings | 10,000 |
| Booking Seats | 20,000 |
| Payments | 10,000 |
| Raw CRM Customers | 200 |
| **Total** | **47,330** |

The theatres are distributed across 10 major Indian cities.

## ✨ Key Features

### 1. Database Design
- Created a relational database with multiple interconnected tables.
- Implemented Primary Keys and Foreign Keys.
- Applied constraints to maintain data integrity.

### 2. SQL Operations
- CREATE, ALTER, DROP and TRUNCATE
- INSERT, UPDATE and DELETE
- WHERE, ORDER BY and GROUP BY
- HAVING and subqueries

### 3. Data Analysis
- Revenue analysis by movie language.
- City-wise revenue comparison.
- Theatre performance analysis.
- Customer booking behavior.
- Payment method analysis.

### 4. Data Cleaning
- Handling NULL values.
- Standardizing customer names and contact details.
- Identifying duplicate records.
- Using ROW_NUMBER() for duplicate detection and removal.
- Creating a cleaned customer table.

### 5. Advanced SQL
- Common Table Expressions (CTEs).
- Recursive CTEs.
- Window Functions.
- ROW_NUMBER(), RANK(), DENSE_RANK().
- LAG() and LEAD().
- Running totals and month-over-month revenue growth.

### 6. Business KPI Analysis
- Total bookings.
- Confirmed bookings.
- Total revenue.
- Average booking value.
- Active customers.
- Cancellation rate.
- Repeat customer rate.
- Customer Lifetime Value (CLV).
- Seat occupancy rate.
- Payment success rate.

### 7. Performance Optimization
- Created indexes on frequently queried columns.
- Optimized queries for booking, customer, show, and payment analysis.

## 💡 Business Questions Answered

- Which languages generate the highest revenue?
- Which theatres perform best?
- Which cities contribute the most revenue?
- Which show timings generate the most sales?
- Who are the high-value customers?
- How many customers repeatedly book tickets?
- What is the theatre seat occupancy rate?
- Which payment methods are most frequently used?
- How much revenue is lost due to cancellations or failed payments?

## 🚀 How to Run the Project

### Prerequisites

- MySQL Server 8.0 or above
- MySQL Workbench

### Installation

**1. Clone the repository**

```bash
git clone https://github.com/Deepakkumar222004/Movie_ticket_booking.git
```

**2. Navigate to the project folder**

```bash
cd Movie_ticket_booking
```

**3. Open the SQL file**

Open `movie_ticket_booking.sql` using MySQL Workbench.

**4. Connect to your MySQL server**

Select your local MySQL connection.

**5. Execute the SQL script**

Run the script to create the database, tables, generate synthetic data, and execute the analytics.

> ⚠️ The script contains `DROP DATABASE IF EXISTS movie_ticket_booking`. Running it again will delete the existing project database and recreate it.

## 📁 Project Structure

```text
Movie_ticket_booking/
│
├── movie_ticket_booking.sql
└── README.md
```

## 👨‍💻 Author

**Deepakkumar S**

B.E. Computer Science and Engineering (Data Science)

GitHub: [Deepakkumar222004](https://github.com/Deepakkumar222004)

## 🔗 Project Repository

[Movie Ticket Booking & Revenue Analytics – GitHub](https://github.com/Deepakkumar222004/Movie_ticket_booking)

---

⭐ This project was developed to practice SQL, database management, data cleaning, and business analytics using a real-world-inspired movie ticket booking scenario.
