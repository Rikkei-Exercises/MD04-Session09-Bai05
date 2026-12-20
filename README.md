# Tối ưu Docker Image cho Notification Service bằng Multi-stage Build

## 1. Tình huống nghiệp vụ & Nguyên nhân vấn đề

**Hiện trạng:** Docker image của **Notification Service** có kích thước lên tới **~850MB**, mặc dù mã nguồn thực tế chỉ vài KB.

**Nguyên nhân gốc rễ:**
Dockerfile hiện tại sử dụng mô hình **Single-stage build** — cài đặt toàn bộ môi trường **JDK + Gradle** (dựa trên base image `gradle:7.6-jdk17`), copy nguyên toàn bộ mã nguồn (`src/`), Gradle Wrapper (`gradlew`, `gradle/`), chạy `./gradlew build` ngay trong container và **giữ nguyên toàn bộ image cồng kềnh đó để chạy production**.

Các thành phần gây dư thừa trong image production cũ:
- **JDK đầy đủ** (trình biên dịch `javac`, công cụ debug/profiling, tài liệu...) trong khi runtime chỉ cần **JRE**.
- **Bộ công cụ Gradle & cache dependencies** (`/home/gradle/.gradle`).
- **Toàn bộ mã nguồn gốc (`src/`)**, cấu hình build (`build.gradle`, `settings.gradle`) và các artifact trung gian trong thư mục `build/`.
- **Hệ điều hành nền (Debian/Ubuntu)** nặng hơn đáng kể so với **Alpine Linux**.

**Đề xuất giải pháp:** Áp dụng **Multi-stage Build** gồm 2 stage tách biệt:
- **Stage 1 (`builder`):** Dùng `gradle:7.6-jdk17` để biên dịch và đóng gói ra file `.jar`.
- **Stage 2 (`runtime`):** Dùng `eclipse-temurin:17-jre-alpine` siêu nhẹ, **chỉ copy duy nhất file `.jar`** từ Stage 1 sang và thiết lập `ENTRYPOINT`. Toàn bộ JDK, Gradle, cache và mã nguồn `src/` sẽ bị loại bỏ hoàn toàn khỏi image cuối cùng.

```mermaid
flowchart LR
    subgraph S1["Stage 1: builder (gradle:7.6-jdk17)"]
        A["Source code + gradlew"] --> B["chmod +x gradlew"]
        B --> C["./gradlew clean build -x test"]
        C --> D["/home/gradle/project/build/libs/*.jar"]
    end

    subgraph S2["Stage 2: runtime (eclipse-temurin:17-jre-alpine)"]
        E["/app/app.jar"] --> F["USER appuser"]
        F --> G["ENTRYPOINT java -jar app.jar"]
    end

    D -- "COPY --from=builder (CHỈ file .jar)" --> E
    S1 -. "Loại bỏ hoàn toàn: JDK, Gradle, cache, src/" .-x S2
```

---

## 2. Bảng so sánh: Single-stage Build vs Multi-stage Build

| Tiêu chí | Single-stage Build (JDK + Gradle + Source code) | Multi-stage Build (Stage 1: Gradle, Stage 2: JRE Alpine) |
| :--- | :--- | :--- |
| **Base image cuối cùng** | `gradle:7.6-jdk17` (nền Debian/Ubuntu + JDK 17 + Gradle 7.6) | `eclipse-temurin:17-jre-alpine` (nền Alpine Linux + JRE 17 tối giản) |
| **Thành phần chứa trong image production** | JDK đầy đủ, Gradle, `.gradle` cache, `gradlew`, toàn bộ thư mục `src/`, file cấu hình build, file trung gian `build/`, file `.jar` | Chỉ gồm Alpine OS tối giản, JRE 17 và **duy nhất file `app.jar`** |
| **Dung lượng dự kiến** | **~850MB** *(ước tính: base ~680–700MB + dependencies/cache ~120–150MB + source/build ~10–30MB)* | **~165–200MB** *(ước tính: JRE Alpine ~160–175MB + file `.jar` ~5–30MB)* — **giảm ~75%–80%** |
| **Bảo mật mã nguồn & Bề mặt tấn công** | **Kém.** Toàn bộ `src/`, cấu hình build và tài nguyên gốc nằm trong image. Ai pull được image hoặc xâm nhập container đều đọc được mã nguồn. Có sẵn `javac`, Gradle và nhiều tiện ích Linux tạo điều kiện cho kẻ tấn công leo thang. | **Rất tốt.** **Không mang theo thư mục `src/`**, `gradlew` hay Gradle. Chỉ chứa bytecode đã đóng gói (`.jar`). Bề mặt tấn công nhỏ, kết hợp chạy bằng **non-root user (`appuser`)** giảm thiểu rủi ro khi bị khai thác. |
| **Ưu điểm** | - Cấu hình Dockerfile ngắn gọn, đơn giản.<br>- Có thể debug/build lại trực tiếp bên trong container nếu cần. | - Dung lượng nhỏ gọn (~165–200MB), tiết kiệm lưu trữ Docker Registry.<br>- Tốc độ `docker push` / `docker pull` và scale container nhanh hơn rõ rệt trong CI/CD & Kubernetes.<br>- Bảo mật cao: không lộ source code, loại bỏ công cụ build không cần thiết.<br>- Chỉ cần duy nhất 1 file `Dockerfile` (không cần script build ngoài). |
| **Nhược điểm** | - Image rất nặng (~850MB), tốn băng thông và dung lượng registry.<br>- Khởi động/triển khai chậm hơn khi pull image mới.<br>- Rủi ro lộ mã nguồn và mở rộng bề mặt tấn công.<br>- Không đạt chuẩn best practice cho môi trường production. | - Dockerfile dài hơn và cần hiểu cơ chế multi-stage (`AS builder`, `COPY --from=`).<br>- Quá trình build lần đầu vẫn tải dependencies trong Stage 1.<br>- Khó debug sâu trong container production do Alpine không có sẵn nhiều công cụ (nếu cần debug có thể dùng ephemeral debug container).<br>- Cần lưu ý lỗi khi `build/libs/` sinh cả `*-plain.jar` và executable `.jar`. |
| **Đánh giá phù hợp** | Chỉ tạm chấp nhận trong môi trường thử nghiệm nội bộ/học tập sơ khai. | **Khuyến nghị bắt buộc** cho Staging và Production. |

> **Ghi chú:** Các con số dung lượng trên là **mức ước tính tiêu chuẩn** dựa trên kích thước điển hình của `gradle:7.6-jdk17` và `eclipse-temurin:17-jre-alpine`; dung lượng thực tế có thể dao động tùy theo số lượng thư viện (dependencies) của Notification Service.

---

## 3. Đối chiếu Dockerfile cũ và Dockerfile Multi-stage đề xuất

### 3.1. Dockerfile Single-stage cũ (không khuyến nghị)

```dockerfile
FROM gradle:7.6-jdk17
WORKDIR /home/gradle/project
COPY . .
RUN chmod +x gradlew && ./gradlew clean build -x test
ENTRYPOINT ["java", "-jar", "/home/gradle/project/build/libs/notification-service.jar"]
```

*Vấn đề:* Toàn bộ `src/`, `gradlew`, Gradle cache và JDK đều nằm lại trong image chạy production (~850MB).

### 3.2. Dockerfile Multi-stage đề xuất (xem file [`Dockerfile`](./Dockerfile))

```dockerfile
# ============================================================
# Stage 1: Builder - Biên dịch và đóng gói ứng dụng bằng Gradle
# ============================================================
FROM gradle:7.6-jdk17 AS builder

# Thiết lập thư mục làm việc khớp với đường dẫn output /home/gradle/project/build/libs/
WORKDIR /home/gradle/project

# Copy toàn bộ mã nguồn và Gradle Wrapper vào builder stage
COPY . .

# Cấp quyền thực thi cho gradlew và build file .jar (bỏ qua bước chạy test)
# Ghi chú: nếu chạy trên Windows bị lỗi CRLF, có thể dùng sed -i 's/\r$//' gradlew trước khi thực thi
RUN chmod +x gradlew && ./gradlew clean build -x test --no-daemon

# ============================================================
# Stage 2: Runtime - Chỉ chứa JRE Alpine tối giản và file .jar
# ============================================================
FROM eclipse-temurin:17-jre-alpine AS runtime

WORKDIR /app

# Tạo non-root user để tăng cường bảo mật khi container vận hành
RUN addgroup -S appgroup && adduser -S appuser -G appgroup

# CHỈ copy file .jar từ /home/gradle/project/build/libs/ của stage builder
# Không mang theo thư mục src/, gradlew, bộ công cụ Gradle hay JDK compiler
# Lưu ý (Spring Boot 2.5+): nếu project sinh cả *-plain.jar và executable .jar,
# cần tắt plain jar bằng `jar { enabled = false }` trong build.gradle hoặc chỉ định rõ tên file .jar
COPY --from=builder --chown=appuser:appgroup /home/gradle/project/build/libs/*.jar app.jar

USER appuser

# Khai báo cổng mặc định (điều chỉnh theo cấu hình thực tế của Notification Service)
EXPOSE 8080

# Dùng exec form để tiến trình Java nhận trực tiếp tín hiệu SIGTERM khi dừng container
ENTRYPOINT ["java", "-jar", "app.jar"]
```

---

## 4. Giải thích chi tiết từng kỹ thuật & Lưu ý thực tế

1. **`FROM gradle:7.6-jdk17 AS builder` & `WORKDIR /home/gradle/project`**
   - Đặt tên alias `builder` cho Stage 1 để Stage 2 có thể tham chiếu bằng `COPY --from=builder`.
   - Thư mục làm việc `/home/gradle/project` đảm bảo Gradle xuất file `.jar` đúng đường dẫn `/home/gradle/project/build/libs/`.
2. **`RUN chmod +x gradlew && ./gradlew clean build -x test --no-daemon`**
   - Đảm bảo `gradlew` có quyền thực thi (đặc biệt quan trọng khi commit mã nguồn từ Windows).
   - `-x test` bỏ qua chạy test trong bước đóng gói container (nên chạy test riêng ở bước CI trước khi build image).
   - `--no-daemon` tránh giữ tiến trình Gradle Daemon không cần thiết trong container build.
3. **`FROM eclipse-temurin:17-jre-alpine AS runtime`**
   - Chỉ sử dụng **JRE 17** trên nền **Alpine Linux** thay vì JDK đầy đủ trên Debian/Ubuntu, giúp cắt giảm phần lớn dung lượng image.
4. **`COPY --from=builder --chown=appuser:appgroup /home/gradle/project/build/libs/*.jar app.jar`**
   - Chỉ lấy artifact `.jar` cần thiết để chạy ứng dụng; toàn bộ `src/`, `build/`, `gradle/`, JDK đều ở lại Stage 1 và bị bỏ đi.
   - **Lưu ý Spring Boot 2.5+:** Nếu project tạo ra 2 file (`notification-service.jar` và `notification-service-plain.jar`), lệnh wildcard `COPY .../*.jar app.jar` sẽ báo lỗi. Cách xử lý chuẩn:
     - Thêm cấu hình `jar { enabled = false }` vào `build.gradle` để chỉ sinh executable fat jar, **hoặc**
     - Chỉ định rõ tên file jar cần copy (ví dụ: `notification-service-1.0.0.jar`).
5. **Chạy với Non-root user (`USER appuser`)**
   - Tránh chạy ứng dụng Java dưới quyền `root`, tuân thủ nguyên tắc *Least Privilege*.
6. **`ENTRYPOINT ["java", "-jar", "app.jar"]`**
   - Dùng *exec form* (mảng JSON) thay vì *shell form* để tiến trình JVM chạy ở PID 1, nhận đúng tín hiệu `SIGTERM` khi Docker/Kubernetes dừng container (*graceful shutdown*).
7. **Tối ưu bổ sung khi triển khai thực tế:**
   - **File [`.dockerignore`](./.dockerignore):** Loại bỏ `.git`, `.gradle`, `build`, `.env`, file IDE... giúp giảm dung lượng build context và tránh lộ file nhạy cảm vào Stage 1.
   - **Tận dụng Docker Layer Cache:** Khi có source code thật, có thể copy `gradlew`, `gradle/`, `build.gradle*`, `settings.gradle*` trước và chạy `./gradlew dependencies --no-daemon`, sau đó mới `COPY src ./src` để lần build sau không phải tải lại dependencies khi chỉ sửa code.
   - **Lỗi CRLF từ Windows:** Nếu `gradlew` bị lỗi `\r: not found` khi build trên Linux container, có thể thêm `sed -i 's/\r$//' gradlew` trước `chmod +x gradlew` (hoặc cấu hình `.gitattributes` với `gradlew text eol=lf`).

---

## 5. Hướng dẫn build, chạy và kiểm tra kết quả

*(Chạy các lệnh sau tại thư mục gốc của project Java/Gradle đã đặt file `Dockerfile` và `.dockerignore`.)*

```bash
# 1. Build Docker image theo mô hình Multi-stage
docker build -t notification-service:multistage .

# 2. Kiểm tra kích thước image sau khi tối ưu (kỳ vọng ~165-200MB)
docker images notification-service

# 3. Chạy container
docker run -d -p 8080:8080 --name notification-service notification-service:multistage

# 4. Xác minh bên trong container KHÔNG còn thư mục src/, gradlew hay Gradle
docker exec notification-service ls -la /app
# Kết quả mong đợi: chỉ có file app.jar
```

---

## 6. Kết luận

Việc chuyển đổi từ **Single-stage** sang **Multi-stage Build** giải quyết triệt để vấn đề DevOps Team gặp phải:
- **Giảm dung lượng image từ ~850MB xuống còn ~150–200MB** (tiết kiệm ~75–80% dung lượng), tăng tốc độ triển khai CI/CD và tiết kiệm chi phí lưu trữ.
- **Nâng cao bảo mật toàn diện**: không mang theo mã nguồn (`src/`), không còn trình biên dịch JDK/Gradle trong image production, và vận hành dưới quyền `appuser` (non-root).

---

## 7. Danh mục file nộp bài

- [`Dockerfile`](./Dockerfile) — Dockerfile chuẩn theo mô hình Multi-stage build.
- [`README.md`](./README.md) — Tài liệu phân tích, bảng so sánh, sơ đồ kiến trúc và hướng dẫn kiểm chứng.
- [`.dockerignore`](./.dockerignore) — Tệp loại trừ build context đi kèm để tối ưu build và bảo mật.
