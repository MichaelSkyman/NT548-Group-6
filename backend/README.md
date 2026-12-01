# Backend Flask

Backend cung cấp REST API cho trang học DevOps. Guest xem chủ đề và làm quiz; Admin dùng JWT để quản lý nội dung. Mã ứng dụng nằm trong `app/`, model và CLI database trong `database/`, migration trong `migrations/`.

## Chạy local

Cách nhanh nhất là chạy cả hệ thống theo [hướng dẫn Docker Compose](../README.md#1-chạy-local-bằng-docker-compose-nhanh-nhất). Để chạy riêng backend, cần Python 3.12 và PostgreSQL đã khởi động. Từ thư mục repo:

```powershell
Copy-Item .env.example .env
# Sửa DB_PASSWORD, SECRET_KEY, JWT_SECRET_KEY và thông số DB trong .env.
Set-Location backend
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
.\.venv\Scripts\python.exe -m database migrate
.\.venv\Scripts\python.exe -m database seed
.\.venv\Scripts\python.exe -m database create-admin --username admin
.\.venv\Scripts\python.exe run.py
```

API nghe ở `http://localhost:8000`. `create-admin` hỏi mật khẩu trong terminal; mật khẩu phải có ít nhất 12 ký tự. Xem [database/README.md](database/README.md) để hiểu kết nối, seed và migration.

## Cấu hình

| Biến | Công dụng |
|---|---|
| `DATABASE_URL` | URL PostgreSQL; nếu đặt thì ưu tiên hơn các biến `DB_*` |
| `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USERNAME`/`DB_USER`, `DB_PASSWORD` | Kết nối PostgreSQL khi không dùng `DATABASE_URL` |
| `DB_SSLMODE`, `DB_SSLROOTCERT` | TLS cho database; local dùng `disable`, RDS dùng `verify-full` và CA |
| `SECRET_KEY` | Ký token phiên làm quiz; đặt giá trị bí mật riêng khi triển khai |
| `JWT_SECRET_KEY` | Ký JWT Admin; đặt giá trị bí mật riêng khi triển khai |
| `JWT_ACCESS_TOKEN_MINUTES` | Thời hạn JWT, mặc định 60 phút |
| `QUIZ_SIZE`, `QUIZ_TOKEN_MAX_AGE` | Số câu hỏi tối đa mỗi lượt (15) và thời hạn token quiz tính bằng giây (3600) |
| `ALLOWED_ORIGINS` | Danh sách origin được CORS cho phép, ngăn cách bằng dấu phẩy |

File `.env.example` là mẫu cho local. Không commit `.env` chứa mật khẩu.

## API

Các URL bên dưới có tiền tố `/api`. Endpoint Admin cần header `Authorization: Bearer <access_token>`, trừ `POST /admin/login`.

| Phương thức | Đường dẫn | Mục đích |
|---|---|---|
| GET | `/health` | Readiness; kiểm tra kết nối DB |
| GET | `/live` | Liveness; chỉ kiểm tra process |
| GET | `/topics` | Danh sách chủ đề công khai |
| GET | `/topics/<slug>` | Nội dung một chủ đề |
| GET | `/quiz/<slug>` | Đề quiz, thứ tự đáp án đã xáo và `quiz_token` |
| POST | `/quiz/submit` | Chấm đáp án theo token của lượt làm bài |
| POST | `/admin/login` | Đăng nhập Admin, trả JWT |
| POST | `/admin/logout` | Vô hiệu hóa phiên Admin hiện tại |
| GET | `/admin/me` | Thông tin Admin hiện tại |
| GET/POST | `/admin/topics` | Danh sách / tạo chủ đề |
| GET/PUT/DELETE | `/admin/topics/<id>` | Xem / sửa / xóa chủ đề |
| GET/POST | `/admin/questions` | Danh sách / tạo câu hỏi; GET nhận `topic_id` hoặc `topic_slug` |
| GET/PUT/DELETE | `/admin/questions/<id>` | Xem / sửa / xóa câu hỏi |
| POST | `/admin/questions/bulk` | Tạo nhiều câu hỏi; lỗi validation làm rollback cả lô |
| GET | `/admin/dashboard` | Thống kê nội dung |

Ví dụ tạo và nộp quiz:

```json
POST /api/quiz/submit
{"quiz_token":"<token từ GET /api/quiz/docker>","answers":{"1":0,"2":1}}
```

`answers` dùng ID câu hỏi làm khóa; giá trị là chỉ số đáp án **trong thứ tự trả về cho lượt quiz đó**, bắt đầu từ 0. API công khai không trả `correct_answer`. Token quiz hết hạn theo `QUIZ_TOKEN_MAX_AGE` và không lưu lịch sử làm bài.

Ví dụ tạo topic khi đã đăng nhập:

```json
POST /api/admin/topics
{"name":"Docker","slug":"docker","description":"Kiến thức cơ bản","content":"# Docker"}
```

Slug chỉ gồm chữ thường, số và dấu gạch ngang. `video_url` nếu có phải là URL HTTPS YouTube hợp lệ. Câu hỏi cần `topic_id` hoặc `topic_slug`, `question_text`, `options` gồm 2–8 chuỗi khác nhau và `correct_answer` là chỉ số bắt đầu từ 0. Lỗi API trả JSON `{"error":"..."}`; lỗi validation có thể kèm `details`. Các mã thường gặp: 400 (dữ liệu), 401 (đăng nhập), 404 (không tìm thấy), 409 (trùng dữ liệu), 500 (lỗi server/DB).

## Kiểm thử

```powershell
Set-Location backend
.\.venv\Scripts\python.exe -m pytest -q -rs
```

Test API mặc định dùng SQLite trong bộ nhớ. Muốn chạy thêm test tích hợp migration/seed/PostgreSQL, đặt `TEST_DATABASE_URL` trỏ đến **database thử nghiệm riêng** có quyền tạo schema rồi chạy lại pytest. Không trỏ vào database chứa dữ liệu cần giữ.

```powershell
$env:TEST_DATABASE_URL = 'postgresql+psycopg://USER:PASSWORD@localhost:5432/TEST_DB'
.\.venv\Scripts\python.exe -m pytest -q -rs --cov=app --cov=database --cov-report=term-missing
```

Trên máy hiện tại: 29 test đạt, 12 test PostgreSQL bị skip khi chưa đặt `TEST_DATABASE_URL`; coverage đo được 77%. Đây là kết quả local, không thay cho kiểm tra Docker/EKS.
