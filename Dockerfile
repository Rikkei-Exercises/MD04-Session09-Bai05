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
