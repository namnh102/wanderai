import {
  Body,
  Controller,
  Delete,
  Get,
  Patch,
  Post,
  Param,
  Query,
  ParseUUIDPipe,
  UseGuards,
  HttpCode,
  HttpStatus,
} from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { JwtAuthGuard } from '../../common/guards/jwt-auth.guard';
import { CurrentUser } from '../../common/decorators/current-user.decorator';
import { RegisterPushDeviceDto } from './dto/push-device.dto';
import { NotificationsService } from './notifications.service';
import { PushNotificationService } from './push-notification.service';

@ApiTags('Notifications')
@ApiBearerAuth()
@UseGuards(JwtAuthGuard)
@Controller('notifications')
export class NotificationsController {
  constructor(
    private readonly notificationsService: NotificationsService,
    private readonly pushNotificationService: PushNotificationService,
  ) {}

  @Post('push-devices')
  @ApiOperation({ summary: 'Gắn thiết bị nhận thông báo đẩy (FCM/APNs) với tài khoản hiện tại' })
  registerPushDevice(
    @CurrentUser() user: { id: string },
    @Body() dto: RegisterPushDeviceDto,
  ) {
    return this.pushNotificationService.registerDevice(user.id, dto);
  }

  @Get('push-devices')
  @ApiOperation({ summary: 'Danh sách thiết bị nhận thông báo đẩy đang gắn với tài khoản hiện tại' })
  listPushDevices(@CurrentUser() user: { id: string }) {
    return this.pushNotificationService.listActiveDevices(user.id);
  }

  @Delete('push-devices/:deviceId')
  @ApiOperation({ summary: 'Bỏ liên kết thiết bị nhận thông báo đẩy khi đăng xuất' })
  unbindPushDevice(
    @CurrentUser() user: { id: string },
    @Param('deviceId') deviceId: string,
  ) {
    return this.pushNotificationService.unbindDevice(user.id, deviceId, 'LOGOUT');
  }

  @Post('push-devices/unbind-all')
  @HttpCode(HttpStatus.OK)
  @ApiOperation({ summary: 'Bỏ liên kết toàn bộ thiết bị nhận thông báo đẩy của tài khoản hiện tại' })
  unbindAllPushDevices(@CurrentUser() user: { id: string }) {
    return this.pushNotificationService.unbindAllForUser(user.id, 'LOGOUT');
  }

  @Get()
  @ApiOperation({ summary: 'Danh sách thông báo trong app và bộ đếm chưa đọc' })
  list(
    @CurrentUser() user: { id: string },
    @Query('limit') rawLimit?: string,
  ) {
    const parsed = rawLimit ? Number.parseInt(rawLimit, 10) : 50;
    const limit = Number.isFinite(parsed) && parsed > 0 ? parsed : 50;
    return this.notificationsService.listForUser(user.id, limit);
  }

  @Get('unread-count')
  @ApiOperation({ summary: 'Số lượng thông báo chưa đọc của người dùng hiện tại' })
  unreadCount(@CurrentUser() user: { id: string }) {
    return this.notificationsService.getUnreadCount(user.id);
  }

  @Patch(':id/read')
  @ApiOperation({ summary: 'Đánh dấu đã đọc một thông báo' })
  markRead(
    @Param('id', new ParseUUIDPipe()) id: string,
    @CurrentUser() user: { id: string },
  ) {
    return this.notificationsService.markRead(id, user.id);
  }

  @Post('read-all')
  @HttpCode(HttpStatus.OK)
  @ApiOperation({ summary: 'Đánh dấu đã đọc tất cả thông báo' })
  markAllRead(@CurrentUser() user: { id: string }) {
    return this.notificationsService.markAllRead(user.id);
  }
}
